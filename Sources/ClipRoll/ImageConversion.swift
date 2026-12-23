import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import libwebp

enum OutputFormat: String, CaseIterable, Sendable {
    case png = "PNG", jpeg = "JPEG", webP = "WebP"

    var type: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .webP: .webP
        }
    }
}

private enum ImageConversionError: Error {
    case invalidOptions, encodingFailed
}

extension Picture {
    func converted(to format: OutputFormat, maxSide: Int, quality: Double) throws -> Data {
        guard maxSide > 0, (0...1).contains(quality) else { throw ImageConversionError.invalidOptions }
        if format == .png, maxSide >= Int(max(pixelSize.width, pixelSize.height)) { return png }
        if format == .webP {
            let image = try render(maxSide: min(maxSide, Int(WEBP_MAX_DIMENSION)))
            return try Self.encodeWebP(image, quality: quality)
        }

        let image = try render(maxSide: maxSide)
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output, format.type.identifier as CFString, 1, nil
        ) else { throw ImageConversionError.encodingFailed }
        let options: [CFString: Any] = format == .jpeg ? [
            kCGImageDestinationLossyCompressionQuality: quality,
            kCGImageDestinationBackgroundColor: CGColor.white,
        ] : [:]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ImageConversionError.encodingFailed }
        return output as Data
    }

    private static func encodeWebP(_ image: CGImage, quality: Double) throws -> Data {
        // WebP needs straight RGBA, not Core Graphics' usual premultiplied pixels.
        // A nil color space requests sRGB from vImage.
        var rgba = vImage_CGImageFormat(
            bitsPerComponent: 8, bitsPerPixel: 32, colorSpace: nil,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
            version: 0, decode: nil, renderingIntent: .defaultIntent
        )
        let pixels = try vImage.PixelBuffer<vImage.Interleaved8x4>(cgImage: image, cgImageFormat: &rgba)
        var output: UnsafeMutablePointer<UInt8>?
        let count = pixels.withUnsafeBufferPointer { bytes in
            WebPEncodeRGBA(bytes.baseAddress, Int32(image.width), Int32(image.height),
                           Int32(pixels.bytesPerRow), Float(quality * 100), &output)
        }
        guard let output, count > 0 else { throw ImageConversionError.encodingFailed }
        return Data(bytesNoCopy: output, count: count, deallocator: .custom { bytes, _ in WebPFree(bytes) })
    }
}
