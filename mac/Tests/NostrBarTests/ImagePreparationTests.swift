import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import NostrBar

struct ImagePreparationTests {
    @Test func smallPNGPreservesTransparencyAndHashesTheEncodedBytes() throws {
        let input = try fixture(width: 80, height: 40, type: .png, transparent: true)
        let prepared = try ImagePreparation.prepare(.data(input))
        let output = try decoded(prepared.data)
        let hash = SHA256.hash(data: prepared.data).map { String(format: "%02x", $0) }.joined()

        #expect(prepared.attachment == ImageAttachment(
            sha256: hash, mimeType: "image/png", width: 80, height: 40, byteCount: prepared.data.count
        ))
        #expect(prepared.attachment.id == hash)
        #expect(alphaAt(output, x: 20, y: 20) == 255)
        #expect(alphaAt(output, x: 60, y: 20) == 0)
        let thumbnail = try decoded(prepared.thumbnail)
        #expect(thumbnail.width == 80)
        #expect(thumbnail.height == 40)
        #expect(alphaAt(thumbnail, x: 60, y: 20) == 0)
    }

    @Test func largeTIFFScreenshotKeepsLosslessPixelsAndHasABoundedThumbnail() throws {
        let input = try fixture(width: 3200, height: 1600, type: .tiff)
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try input.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let prepared = try ImagePreparation.prepare(.file(url))
        let output = try decoded(prepared.data)
        let thumbnail = try decoded(prepared.thumbnail)

        #expect(prepared.attachment.mimeType == "image/png")
        #expect(output.width == 2560)
        #expect(output.height == 1280)
        #expect(thumbnail.width == 420)
        #expect(thumbnail.height == 210)
        #expect(pixelAt(output, x: 640, y: 640) == [255, 0, 0, 255])
        #expect(pixelAt(output, x: 1920, y: 640) == [0, 0, 255, 255])
    }

    @Test func JPEGAppliesOrientationAndStripsLocationAndExifMetadata() throws {
        let input = try fixture(width: 80, height: 40, type: .jpeg, properties: [
            kCGImagePropertyOrientation: CGImagePropertyOrientation.right.rawValue,
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLatitude: 52.52,
                kCGImagePropertyGPSLongitudeRef: "E",
                kCGImagePropertyGPSLongitude: 13.405
            ],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "private comment"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFArtist: "private author"]
        ])
        let sourceProperties = try properties(input)
        #expect(sourceProperties[kCGImagePropertyGPSDictionary] != nil)
        #expect((sourceProperties[kCGImagePropertyExifDictionary] as? NSDictionary)?[kCGImagePropertyExifUserComment] != nil)
        #expect((sourceProperties[kCGImagePropertyTIFFDictionary] as? NSDictionary)?[kCGImagePropertyTIFFArtist] != nil)
        let prepared = try ImagePreparation.prepare(.data(input))
        let outputProperties = try properties(prepared.data)
        let output = try decoded(prepared.data)
        let upperPixel = try #require(pixelAt(output, x: 20, y: 20))
        let lowerPixel = try #require(pixelAt(output, x: 20, y: 60))

        #expect(prepared.attachment.mimeType == "image/jpeg")
        #expect(output.width == 40)
        #expect(output.height == 80)
        #expect(upperPixel[0] > 220)
        #expect(upperPixel[2] < 30)
        #expect(lowerPixel[0] < 30)
        #expect(lowerPixel[2] > 220)
        #expect(outputProperties[kCGImagePropertyGPSDictionary] == nil)
        #expect((outputProperties[kCGImagePropertyExifDictionary] as? NSDictionary)?[kCGImagePropertyExifUserComment] == nil)
        #expect((outputProperties[kCGImagePropertyTIFFDictionary] as? NSDictionary)?[kCGImagePropertyTIFFArtist] == nil)
        #expect((outputProperties[kCGImagePropertyOrientation] as? Int ?? 1) == 1)
    }

    @Test func rejectsInvalidUnsupportedAndOversizedInputs() throws {
        #expect(throws: ImagePreparation.Failure.invalidImage) {
            try ImagePreparation.prepare(.data(Data([0xde, 0xad])))
        }
        let gif = try fixture(width: 10, height: 10, type: .gif)
        #expect(throws: ImagePreparation.Failure.unsupportedImage) {
            try ImagePreparation.prepare(.data(gif))
        }
        #expect(throws: ImagePreparation.Failure.inputTooLarge) {
            try ImagePreparation.prepare(.data(Data(count: 50 * 1024 * 1024 + 1)))
        }
    }

    func fixture(
        width: Int,
        height: Int,
        type: UTType,
        transparent: Bool = false,
        properties: [CFString: Any] = [:]
    ) throws -> Data {
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        if !transparent {
            context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
            context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        }
        let bytes = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(bytes, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), properties as CFDictionary)
        try #require(CGImageDestinationFinalize(destination))
        return bytes as Data
    }

    private func decoded(_ data: Data) throws -> CGImage {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    private func properties(_ data: Data) throws -> NSDictionary {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as NSDictionary?)
    }

    private func pixelAt(_ image: CGImage, x: Int, y: Int) -> [UInt8]? {
        guard let sample = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8,
            bytesPerRow: 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        guard let context else { return nil }
        context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return pixel
    }

    private func alphaAt(_ image: CGImage, x: Int, y: Int) -> UInt8? {
        pixelAt(image, x: x, y: y)?.last
    }
}
