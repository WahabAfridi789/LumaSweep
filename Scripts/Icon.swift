import SwiftUI
@main
struct Icon {
    @MainActor static func main() throws {
        let renderer = ImageRenderer(content: Emblem())
        guard let image = renderer.cgImage,
              let png = NSBitmapImageRep(cgImage: image).representation(using:.png, properties:[:])
        else { throw NSError(domain:"Could not render the app icon", code:1) }
        try png.write(to:URL(fileURLWithPath:CommandLine.arguments[1]))
    }
}
