import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct ImageAttachment: Codable, Equatable, Sendable, Identifiable {
    let sha256: String
    let mimeType: String
    let width: Int
    let height: Int
    let byteCount: Int

    var id: String { sha256 }
}

enum ImageInput: Sendable {
    case file(URL)
    case data(Data)
}

struct PreparedImage: Sendable {
    let attachment: ImageAttachment
    let data: Data
    let thumbnail: Data
}

enum ImagePreparation {
    enum Failure: LocalizedError {
        case unreadableFile
        case inputTooLarge
        case unsupportedImage
        case dimensionsTooLarge
        case invalidImage
        case encodingFailed

        var errorDescription: String? {
            switch self {
            case .unreadableFile: "The image file could not be opened."
            case .inputTooLarge: "Choose an image no larger than 50 MiB."
            case .unsupportedImage: "Choose a PNG, JPEG, HEIC, HEIF, or TIFF image."
            case .dimensionsTooLarge: "Choose an image with at most 100 megapixels and 32,768 pixels on each side."
            case .invalidImage: "The image is incomplete or could not be decoded."
            case .encodingFailed: "The image could not be prepared for attachment."
            }
        }
    }

    private enum Format {
        case png, jpeg

        var identifier: String {
            switch self {
            case .png: UTType.png.identifier
            case .jpeg: UTType.jpeg.identifier
            }
        }

        var mimeType: String {
            switch self {
            case .png: "image/png"
            case .jpeg: "image/jpeg"
            }
        }
    }

    private static let maximumInputBytes = 50 * 1024 * 1024
    private static let maximumSourceSide = 32_768
    private static let maximumSourcePixels = 100_000_000
    private static let maximumOutputSide = 2560
    static let maximumOutputBytes = 20 * 1024 * 1024
    private static let reducedOutputSide = 2200
    private static let maximumThumbnailSide = 420

    static func prepare(_ input: ImageInput) throws -> PreparedImage {
        let data = try inputData(input)
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions),
              let identifier = CGImageSourceGetType(source) as String? else {
            throw Failure.invalidImage
        }
        let preservesFineDetail: Bool
        switch identifier {
        case UTType.png.identifier, UTType.tiff.identifier:
            preservesFineDetail = true
        case UTType.jpeg.identifier, UTType.heic.identifier, UTType.heif.identifier:
            preservesFineDetail = false
        default:
            throw Failure.unsupportedImage
        }

        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard index < CGImageSourceGetCount(source),
              CGImageSourceGetStatusAtIndex(source, index) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, index, sourceOptions) as NSDictionary?,
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else {
            throw Failure.invalidImage
        }
        guard width <= maximumSourceSide, height <= maximumSourceSide,
              width * height <= maximumSourcePixels else {
            throw Failure.dimensionsTooLarge
        }

        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: min(max(width, height), maximumOutputSide)
        ]
        guard let oriented = CGImageSourceCreateThumbnailAtIndex(source, index, thumbnailOptions as CFDictionary) else {
            throw Failure.invalidImage
        }

        // A fresh raster retains the displayed pixels and drops source metadata and custom profiles.
        let format: Format = preservesFineDetail || hasAlpha(oriented) ? .png : .jpeg
        var pixels = try render(oriented, maximumSide: maximumOutputSide, format: format)
        var encoded = try encode(pixels, format: format)
        if encoded.count > maximumOutputBytes {
            // A noisy 2560-pixel RGBA PNG can exceed the byte limit even without metadata.
            pixels = try render(pixels, maximumSide: reducedOutputSide, format: format)
            encoded = try encode(pixels, format: format)
        }
        guard encoded.count <= maximumOutputBytes else { throw Failure.encodingFailed }
        let thumbnail = try makeThumbnail(pixels, encoded: encoded, format: format)
        let attachment = ImageAttachment(
            sha256: SHA256.hash(data: encoded).map { String(format: "%02x", $0) }.joined(),
            mimeType: format.mimeType,
            width: pixels.width,
            height: pixels.height,
            byteCount: encoded.count
        )
        return PreparedImage(attachment: attachment, data: encoded, thumbnail: thumbnail)
    }

    private static func inputData(_ input: ImageInput) throws -> Data {
        let data: Data
        switch input {
        case .data(let bytes):
            data = bytes
        case .file(let url):
            guard url.isFileURL else { throw Failure.unreadableFile }
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }

            do {
                let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard values.isRegularFile == true else { throw Failure.unreadableFile }
                if let size = values.fileSize, size > maximumInputBytes {
                    throw Failure.inputTooLarge
                }
                let file = try FileHandle(forReadingFrom: url)
                defer { try? file.close() }
                data = try file.read(upToCount: maximumInputBytes + 1) ?? Data()
            } catch let error as Failure {
                throw error
            } catch {
                throw Failure.unreadableFile
            }
        }

        guard data.count <= maximumInputBytes else { throw Failure.inputTooLarge }
        guard !data.isEmpty else { throw Failure.invalidImage }
        return data
    }

    private static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: false
        default: true
        }
    }

    private static func render(_ image: CGImage, maximumSide: Int, format: Format) throws -> CGImage {
        let longestSide = max(image.width, image.height)
        let scale = min(maximumSide, longestSide)
        let width = max(1, image.width * scale / longestSide)
        let height = max(1, image.height * scale / longestSide)
        let alpha: CGImageAlphaInfo = format == .png && hasAlpha(image) ? .premultipliedLast : .noneSkipLast
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: 0, space: colorSpace, bitmapInfo: alpha.rawValue
              ) else {
            throw Failure.encodingFailed
        }
        context.interpolationQuality = .high
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let raster = context.makeImage() else { throw Failure.encodingFailed }
        return raster
    }

    private static func encode(_ image: CGImage, format: Format) throws -> Data {
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(bytes, format.identifier as CFString, 1, nil) else {
            throw Failure.encodingFailed
        }
        let options: CFDictionary? = format == .jpeg
            ? [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary
            : nil
        CGImageDestinationAddImage(destination, image, options)
        guard CGImageDestinationFinalize(destination) else { throw Failure.encodingFailed }
        return bytes as Data
    }

    private static func makeThumbnail(_ image: CGImage, encoded: Data, format: Format) throws -> Data {
        let longestSide = max(image.width, image.height)
        guard longestSide > maximumThumbnailSide else { return encoded }
        let thumbnail = try render(image, maximumSide: maximumThumbnailSide, format: format)
        return try encode(thumbnail, format: format)
    }
}
