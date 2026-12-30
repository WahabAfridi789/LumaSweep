import Foundation
import Darwin
import CryptoKit
import ImageIO
import CoreGraphics

enum CheckedRead {
    static func withFile<T>(_ path: String, _ expected: Fingerprint, _ action: (FileHandle) throws -> T) throws -> T {
        guard expected.regular, expected.uid == getuid(), expected.links == 1, !expected.restricted else {
            throw SweepError("File is not eligible for local comparison.")
        }
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard fd >= 0 else { throw SafeFS.failure() }
        defer { close(fd) }
        guard try SafeFS.info(fd) == expected else { throw SweepError("File changed before comparison.") }
        let result = try action(FileHandle(fileDescriptor: fd, closeOnDealloc: false))
        guard try SafeFS.info(fd) == expected else { throw SweepError("File changed during comparison.") }
        return result
    }

    // A short prefix can rule out a match, never establish one. Full digests
    // and byte-for-byte verification are still required for every exact group.
    static func digest(_ entry: Entry, prefixOnly: Bool = false,
                       cancelled: () -> Bool = { Task.isCancelled }) throws -> Data {
        try withFile(entry.path, entry.stamp) { handle in
            let length = prefixOnly ? min(entry.size,16_384) : entry.size
            var h = SHA256()
            var count: Int64 = 0
            while count < length {
                if cancelled() { throw CancellationError() }
                let next = Int(min(512*1024,length - count))
                try autoreleasepool {
                    guard let chunk = try handle.read(upToCount: next), !chunk.isEmpty else {
                        throw SweepError("Incomplete read during duplicate scan.")
                    }
                    h.update(data: chunk)
                    count += Int64(chunk.count)
                }
            }
            return Data(h.finalize())
        }
    }
    static func same(_ entry: Entry, path: String, stamp: Fingerprint,
                     cancelled: () -> Bool = { Task.isCancelled }) throws -> Bool {
        guard entry.stamp.size == stamp.size, entry.stamp.inode != stamp.inode else { return false }
        return try withFile(entry.path,entry.stamp) { a in
            try withFile(path,stamp) { b in
                var count: Int64 = 0
                while count < stamp.size {
                    if cancelled() { throw CancellationError() }
                    let next = Int(min(512*1024,stamp.size - count))
                    let equal = try autoreleasepool { () throws -> Bool in
                        guard let data = try a.read(upToCount:next), !data.isEmpty,
                              try b.read(upToCount:data.count) == data else { return false }
                        count += Int64(data.count)
                        return true
                    }
                    if !equal { return false }
                }
                return count == stamp.size
            }
        }
    }

    static func data(_ path: String, _ stamp: Fingerprint, limit: Int64) throws -> Data {
        guard stamp.size > 0 && stamp.size <= limit else { throw SweepError("File outside comparison size limits.") }
        return try withFile(path,stamp) { h in
            guard let bytes = try h.read(upToCount: Int(stamp.size)), bytes.count == Int(stamp.size) else {
                throw SweepError("Unable to read the full local file.")
            }
            return bytes
        }
    }
    static func isPicture(_ path: String) -> Bool {
        ["jpg","jpeg","heif","heic","tiff","tif","webp","png","bmp","gif","avif"].contains((path as NSString).pathExtension.lowercased())
    }
    static func preview(_ file: Entry, pixels: Int) throws -> CGImage {
        try preview(file.path, stamp:file.stamp, pixels:pixels)
    }
    static func preview(_ path: String, stamp: Fingerprint, pixels: Int) throws -> CGImage {
        let contents = try data(path,stamp,limit:64_000_000)
        let options: [CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceThumbnailMaxPixelSize:pixels, kCGImageSourceCreateThumbnailWithTransform:true,
            kCGImageSourceShouldCacheImmediately:true]
        guard let src = CGImageSourceCreateWithData(contents as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(src,0,options as CFDictionary)
        else { throw SweepError("ImageIO could not read this image.") }
        return image
    }
}

struct ImageSignature {
    let ratio: Double
    let pixels: [UInt8]
    let mean: Int
    let edges: UInt64

    init(_ file: Entry) throws {
        try self.init(path:file.path, stamp:file.stamp)
    }
    init(path: String, stamp: Fingerprint) throws {
        let image = try CheckedRead.preview(path,stamp:stamp,pixels:80)
        ratio = Double(image.width)/Double(image.height)
        var raw = [UInt8](repeating:0,count:16*16*4)
        let ok = raw.withUnsafeMutableBytes { storage -> Bool in
            guard let ctx = CGContext(data:storage.baseAddress,width:16,height:16,bitsPerComponent:8,
                    bytesPerRow:64,space:CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(image,in:CGRect(x:0,y:0,width:16,height:16))
            return true
        }
        guard ok else { throw SweepError("Could not render thumbnail.") }
        pixels = raw
        var values = [Int]()
        for i in stride(from:0,to:raw.count,by:4) {
            values.append((Int(raw[i])*3 + Int(raw[i+1])*6 + Int(raw[i+2]))/10)
        }
        mean = values.reduce(0,+)/256
        var code: UInt64 = 0
        for y in 0..<8 {
            for x in 0..<8 {
                let i = y*32 + x*2
                if values[i] > values[i+1] + 3 { code |= UInt64(1) << (y*8+x) }
            }
        }
        edges = code
    }
    func resembles(_ other: ImageSignature) -> Bool {
        guard abs(ratio - other.ratio) <= max(ratio,other.ratio)*0.13,
              abs(mean-other.mean) < 24, (edges ^ other.edges).nonzeroBitCount <= 13 else { return false }
        var error = 0
        for i in pixels.indices {
            error += abs(Int(pixels[i])-Int(other.pixels[i]))
            if error > 14*pixels.count { return false }
        }
        return true
    }
}

struct Matching {
    let cancelled: () -> Bool
    let progress: (String) -> Void

    // A group always retains its first file. Exact copies have precedence over visual matches.
    func evaluate(_ candidates: [Entry], report: inout Report, exactOnly: Bool = false) throws -> [Entry] {
        var records: [String:MatchLink] = [:]
        var groups: [Cluster] = []
        // Buckets, digests and sort buffers only need offsets. Keep the checked
        // fingerprints and paths in the original candidate array throughout.
        let bySize = Dictionary(grouping: candidates.indices) { candidates[$0].size }
        var processed = 0
        var last = Date.distantPast
        func update(_ message: @autoclosure () -> String) {
            let now = Date()
            guard now.timeIntervalSince(last) >= 0.15 else { return }
            last = now
            progress(message())
        }
        for bucket in bySize.values where bucket.count > 1 {
            var comparable: [Int]
            if candidates[bucket[0]].size >= 1_000_000 {
                var prefixes = [Data:[Int]]()
                for index in bucket {
                    let file = candidates[index]
                    if cancelled() { throw CancellationError() }
                    processed += 1
                    update("Checking duplicates · \(processed.formatted())")
                    do {
                        let key = try CheckedRead.digest(file,prefixOnly:true,cancelled:cancelled)
                        prefixes[key,default:[]].append(index)
                    } catch is CancellationError { throw CancellationError() }
                    catch { report.warn(file.path,error.localizedDescription) }
                }
                comparable = prefixes.values.filter { $0.count > 1 }.flatMap { $0 }
            } else { comparable = bucket }
            var byContent = [Data:[Int]]()
            for index in comparable {
                let file = candidates[index]
                if cancelled() { throw CancellationError() }
                if file.size < 1_000_000 { processed += 1 }
                update("Checking duplicates · \(processed.formatted())")
                do { byContent[try CheckedRead.digest(file,cancelled:cancelled),default:[]].append(index) }
                catch is CancellationError { throw CancellationError() }
                catch { report.warn(file.path,error.localizedDescription) }
            }
            for equal in byContent.values where equal.count > 1 {
                let ordered = equal.sorted {
                    let a = candidates[$0], b = candidates[$1]
                    return a.stamp.modified == b.stamp.modified ? a.path < b.path : a.stamp.modified < b.stamp.modified
                }
                let first = candidates[ordered[0]]
                var verified = [first.path]
                for index in ordered.dropFirst() {
                    let file = candidates[index]
                    do {
                        update("Verifying duplicates · \(processed.formatted())")
                        if try CheckedRead.same(file,path:first.path,stamp:first.stamp,cancelled:cancelled) { verified.append(file.path) }
                    } catch is CancellationError { throw CancellationError() }
                    catch { report.warn(file.path,error.localizedDescription) }
                }
                guard verified.count > 1 else { continue }
                groups.append(Cluster(kind: .duplicate, paths: verified))
                records[first.path] = MatchLink(anchor: first.path, stamp: first.stamp, keep: true, exact: true)
                let copy = MatchLink(anchor: first.path, stamp: first.stamp, keep: false, exact: true)
                for path in verified.dropFirst() { records[path] = copy }
            }
        }
        var images = exactOnly ? [Int]() : candidates.indices.filter {
            let path = candidates[$0].path
            return CheckedRead.isPicture(path) && records[path]?.keep != false
        }
        images.sort {
            let a = candidates[$0], b = candidates[$1]
            let lockedA = records[a.path] != nil, lockedB = records[b.path] != nil
            if lockedA != lockedB { return lockedA }
            return a.size == b.size ? a.path < b.path : a.size > b.size
        }
        if images.count > 6000 { report.warn("Similar Images","Comparison is limited to 6,000 images. Choose a smaller folder for a complete comparison.") }
        var leaders: [(Int,ImageSignature)] = []
        var families = [Int:[String]]()
        for (index,offset) in images.prefix(6000).enumerated() {
            let file = candidates[offset]
            if cancelled() { throw CancellationError() }
            update("Comparing images · \(index+1) of \(min(6000,images.count))")
            if cancelled() { throw CancellationError() }
            do {
                let code = try autoreleasepool { try ImageSignature(file) }
                if cancelled() { throw CancellationError() }
                if let first = leaders.first(where:{code.resembles($0.1)})?.0 {
                    families[first,default:[candidates[first].path]].append(file.path)
                } else { leaders.append((offset,code)) }
            } catch is CancellationError { throw CancellationError() }
            catch { report.warn(file.path,error.localizedDescription) }
        }
        if cancelled() { throw CancellationError() }
        for (index, paths) in families {
            let first = candidates[index]
            groups.append(Cluster(kind: .similar, paths: paths))
            if records[first.path] == nil {
                records[first.path] = MatchLink(anchor: first.path, stamp: first.stamp, keep: true, exact: false)
            }
            let copy = MatchLink(anchor: first.path, stamp: first.stamp, keep: false, exact: false)
            for path in paths.dropFirst() where records[path] == nil { records[path] = copy }
        }
        report.clusters = groups
        guard !records.isEmpty else { return [] }
        return candidates.compactMap { item in
            guard let link = records.removeValue(forKey: item.path) else { return nil }
            let reason = (link.keep ? "Kept as the reference. " : "") +
                (link.exact ? "Byte-for-byte match. File names and metadata can differ." : "Similar image structure and color. Review both originals.")
            return Entry(path:item.path,kind:link.exact ? .duplicate : .similar,reason:reason,stamp:item.stamp,
                         parent:item.parent,match:link,primary:item.primary)
        }
    }
}
