import Foundation
import CoreGraphics

// Serial actor lanes bound expensive decoding to two images at once. The decode
// runs in the caller's task, so cancelled offscreen requests skip the queue.
actor ThumbnailLane {
    private let images = NSCache<NSString,CGImage>()
    init() {
        images.countLimit = 96
        images.totalCostLimit = 12 * 1024 * 1024
    }
    func clear() { images.removeAllObjects() }
    func image(_ item: Entry, pixels: Int) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let st = item.stamp
        let key = "\(pixels):\(st.device):\(st.inode):\(st.size):\(st.modified):\(st.modifiedNS):\(st.changed):\(st.changedNS):\(item.path)" as NSString
        if let cached = images.object(forKey:key) { return cached }
        let image = autoreleasepool { try? CheckedRead.preview(item,pixels:pixels) }
        guard let image, !Task.isCancelled else { return nil }
        images.setObject(image,forKey:key,cost:image.height * image.bytesPerRow)
        return image
    }
}

struct ThumbnailPool {
    static let shared = ThumbnailPool()
    private let lanes = [ThumbnailLane(),ThumbnailLane()]
    func clear() async {
        for lane in lanes { await lane.clear() }
    }
    func load(_ item: Entry,pixels: Int) async -> CGImage? {
        await lanes[item.path.hashValue & 1].image(item,pixels:pixels)
    }
}
