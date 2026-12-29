import Foundation

/// A display filter only. The scan and cleanup policy always decide eligibility.
/// Classifying the final suffix uses no file reads, downloads, or app launches.
enum ClutterType: String, CaseIterable {
    case all = "All types"
    case video = "Videos"
    case image = "Images"
    case audio = "Audio"
    case document = "Documents"
    case archive = "Archives"
    case other = "Other"

    var symbol: String {
        switch self {
        case .all: return "square.grid.2x2.fill"
        case .video: return "film"
        case .image: return "photo.fill"
        case .audio: return "waveform"
        case .document: return "doc.text.fill"
        case .archive: return "doc.zipper"
        case .other: return "doc.fill"
        }
    }

    private static let extensions: [String: Self] = {
        let groups: [(Self, String)] = [
            (.video, "3gp 3g2 avi flv m2ts m4v mkv mov mp4 mpeg mpg mts ogv qt ts vob webm wmv"),
            (.image, "arw avif bmp cr2 cr3 dng gif heic heif ico jfif jpeg jpg jxl nef orf png psd raf raw rw2 svg tif tiff webp"),
            (.audio, "aac aif aiff alac amr caf flac m4a m4b mid midi mp3 oga ogg opus wav wma"),
            (.document, "csv doc docx epub html htm key md numbers odg odp ods odt pages pdf ppt pptx rtf tex tsv txt xls xlsx"),
            (.archive, "7z bz2 cab dmg gz iso lz lzma rar tar tbz tbz2 tgz txz xip xz zip zst")
        ]
        var lookup = [String: Self]()
        for (kind, list) in groups {
            for suffix in list.split(separator: " ") { lookup[String(suffix)] = kind }
        }
        return lookup
    }()

    static func classify(_ path: String) -> Self {
        extensions[(path as NSString).pathExtension.lowercased()] ?? .other
    }
}

extension Kind {
    var largeOrOld: Bool { self == .large || self == .old || self == .both }
}
