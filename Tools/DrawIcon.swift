import AppKit
import SwiftUI

@main
struct DrawIcon {
    @MainActor static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let side = CGFloat(points * scale)
                let renderer = ImageRenderer(content: Artwork(icon: true).frame(width: side, height: side))
                guard let image = renderer.cgImage,
                      let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
                else { throw CocoaError(.fileWriteUnknown) }
                let suffix = scale == 2 ? "@2x" : ""
                try data.write(to: folder.appendingPathComponent("icon_\(points)x\(points)\(suffix).png"))
            }
        }
    }
}
