import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ClipRoll

struct ImageConversionTests {
    private func bitmap(width: Int, height: Int) throws -> CGContext {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        return try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    }

    // Transparent, half-transparent red, and opaque blue vertical bands.
    private func picture(width: Int = 90, height: Int = 60) throws -> Picture {
        let context = try bitmap(width: width, height: height)
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 0.5)
        context.fill(CGRect(x: width / 3, y: 0, width: width / 3, height: height))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: 2 * width / 3, y: 0, width: width / 3, height: height))
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        try #require(CGImageDestinationFinalize(destination))
        return try Picture(data: data as Data)
    }

    @Test(arguments: [(OutputFormat.png, UTType.png), (.jpeg, .jpeg), (.webP, .webP)])
    func formatAndDimensions(format: OutputFormat, type: UTType) throws {
        let original = try picture()
        #expect(format.type == type)
        for (limit, width, height) in [(45, 45, 30), (900, 90, 60)] {
            let data = try original.converted(to: format, maxSide: limit, quality: 0.85)
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            #expect(CGImageSourceGetType(source) as String? == type.identifier)
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(image.width == width)
            #expect(image.height == height)
            if format == .png, limit == 900 { #expect(data == original.png) }
        }
    }

    @Test(arguments: OutputFormat.allCases)
    func alphaAndColor(format: OutputFormat) throws {
        let data = try picture().converted(to: format, maxSide: 45, quality: 0.95)
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let context = try bitmap(width: image.width, height: image.height)
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let pixels = try #require(context.makeImage()?.dataProvider?.data) as Data

        // Sample the middle of each band in premultiplied sRGB.
        func check(_ x: Int, _ expected: [Int]) {
            let offset = context.bytesPerRow * (image.height / 2) + 4 * x
            let actual = pixels[offset..<(offset + 4)].map(Int.init)
            #expect(zip(actual, expected).allSatisfy { abs($0 - $1) <= 8 }, "Expected \(expected), got \(actual)")
        }
        check(image.width / 6, format == .jpeg ? [255, 255, 255, 255] : [0, 0, 0, 0])
        check(image.width / 2, format == .jpeg ? [255, 127, 127, 255] : [128, 0, 0, 128])
        check(5 * image.width / 6, [0, 0, 255, 255])
    }

    @Test(arguments: [OutputFormat.jpeg, .webP])
    func lossyQuality(format: OutputFormat) throws {
        let original = try picture()
        let low = try original.converted(to: format, maxSide: 90, quality: 0)
        let high = try original.converted(to: format, maxSide: 90, quality: 1)
        #expect(low != high)
    }

    @Test func webPDimensionLimit() throws {
        let data = try picture(width: 3, height: 16_384).converted(to: .webP, maxSide: 16_384, quality: 0.8)
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.height == 16_383)
    }

    @Test func invalidOptions() throws {
        let original = try picture()
        #expect(throws: (any Error).self) { try original.converted(to: .png, maxSide: 0, quality: 1) }
        #expect(throws: (any Error).self) { try original.converted(to: .webP, maxSide: 90, quality: .nan) }
    }
}
