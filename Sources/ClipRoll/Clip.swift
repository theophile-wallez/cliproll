import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension String {
    // Some macOS helpers publish only U+200E. Test for visible content rather than
    // removing direction marks or joiners from legitimate localized names.
    var visibleAppName: String? {
        let visible = unicodeScalars.contains { scalar in
            let properties = scalar.properties
            return !properties.isWhitespace && !properties.isDefaultIgnorableCodePoint
                && properties.generalCategory != .control && properties.generalCategory != .format
        }
        return visible ? self : nil
    }
}

struct ClipSource: Codable, Equatable, Sendable {
    let bundleID: String
    let name: String

    // Older encrypted records may already contain an invisible label.
    var displayName: String { name.visibleAppName ?? bundleID }
}

struct Clip: Identifiable, Sendable {
    enum Content: Sendable {
        case text(String)
        case image(Picture)
    }

    let id: SHA256.Digest
    let content: Content
    let title: String
    let cost: Int
    var date = Date()
    var source: ClipSource?
    var pinned = false
    var recognizedText: String?
    var recognitionFailed = false
    private(set) var kind: TextKind = .text

    init(text: String) {
        kind = TextKind.classify(text)
        id = SHA256.hash(data: Data(text.utf8))
        content = .text(text)
        title = text.prefix(160).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        cost = text.utf8.count
    }

    init(image: Picture) {
        id = SHA256.hash(data: image.png)
        content = .image(image)
        title = image.filename ?? "Image"
        cost = image.png.count
    }

    var isImage: Bool {
        if case .image = content { return true }
        return false
    }

    func matches(_ query: String) -> Bool {
        if query.isEmpty || source?.displayName.localizedStandardContains(query) == true { return true }
        if recognizedText?.localizedStandardContains(query) == true { return true }
        switch content {
        case .text(let value): return value.localizedStandardContains(query)
        case .image(let image): return "\(title) \(image.dimensions)".localizedStandardContains(query)
        }
    }
}

struct Picture: Sendable {
    let png: Data
    let filename: String?
    let pixelSize: CGSize
    var dimensions: String { "\(Int(pixelSize.width)) × \(Int(pixelSize.height))" }

    static let byteLimit = 64 * 1024 * 1024

    // History only owns encoded data. Cells request a raster at their display size.
    func render(maxSide: Int) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil) else { throw CaptureError.unreadable }
        return try Self.render(source, maxSide: min(maxSide, Int(max(pixelSize.width, pixelSize.height))))
    }

    private static func render(_ source: CGImageSource, maxSide: Int) throws -> CGImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw CaptureError.unreadable }
        return image
    }

    init(data: Data, filename: String? = nil) throws {
        guard data.count <= Self.byteLimit else { throw CaptureError.tooLarge }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source), UTType(type as String)?.conforms(to: .image) == true,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { throw CaptureError.unreadable }
        guard width <= 48_000_000 / height, max(width, height) <= 32_768 else {
            throw CaptureError.tooLarge
        }
        let rotated = (properties[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        pixelSize = rotated ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        self.filename = filename

        if type as String == UTType.png.identifier {
            guard CGImageSourceGetStatus(source) == .statusComplete,
                  CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) != nil
            else { throw CaptureError.unreadable }
            png = data
        } else {
            // A TIFF screenshot or a copied JPEG/HEIC file becomes a portable PNG.
            let full = try Self.render(source, maxSide: max(width, height))
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(
                output, UTType.png.identifier as CFString, 1, nil
            ) else { throw CaptureError.unreadable }
            CGImageDestinationAddImage(destination, full, nil)
            guard CGImageDestinationFinalize(destination) else { throw CaptureError.unreadable }
            guard output.length <= Self.byteLimit else { throw CaptureError.tooLarge }
            png = output as Data
        }
    }
}

enum CaptureError: Error {
    case tooLarge, unreadable
}
