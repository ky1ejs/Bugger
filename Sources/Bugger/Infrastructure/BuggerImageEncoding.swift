import ImageIO
import UIKit

/// How Bugger encodes the screenshots it makes or loads, so they upload quickly from a phone.
///
/// - Screenshots are capped at 2 pixels per point. A 3x screenshot has more than twice the pixels of a
///   2x one, and 2x keeps UI text sharp.
/// - Each screenshot is encoded as both PNG and JPEG. PNG is sent unless the JPEG is at least a
///   quarter smaller: lossless PNG keeps UI text and annotation strokes sharp, and photos and
///   artwork, where PNG runs to several megabytes, go as JPEG.
enum BuggerImageEncoding {
    static let maxScale: CGFloat = 2
    static let jpegCompressionQuality: CGFloat = 0.85
    /// The JPEG is sent only when it is smaller than this fraction of the PNG.
    static let jpegMaxSizeRelativeToPNG = 0.75
    /// The longest edge, in pixels, of an image picked from the photo library. It is above the
    /// largest iPhone or iPad screenshot (2752 on a 13-inch iPad), so screenshots keep their size,
    /// and a camera photo of up to 48 megapixels shrinks to about 7.
    static let maxPickedPixelDimension: CGFloat = 3072

    /// The screen Bugger runs on, for telling whether a picked screenshot was taken on it.
    struct Screen: Equatable, Sendable {
        /// The size of a screenshot of this screen, in pixels, in either orientation.
        let pixelSize: CGSize
        let scale: CGFloat
    }

    /// Encoded image bytes with their type.
    struct Encoded: Equatable {
        enum Format: Equatable {
            case png, jpeg
        }

        let data: Data
        let format: Format

        var mimeType: String {
            switch format {
            case .png: "image/png"
            case .jpeg: "image/jpeg"
            }
        }

        var fileExtension: String {
            switch format {
            case .png: "png"
            case .jpeg: "jpg"
            }
        }

        func attachment(id: UUID = UUID(), filenameStem: String) -> BugReportAttachment {
            BugReportAttachment(id: id, data: data, mimeType: mimeType, filename: "\(filenameStem).\(fileExtension)")
        }
    }

    /// A renderer format for screenshots: opaque, sRGB, at `scale`. sRGB keeps the bitmap at
    /// 4 bytes a pixel; the default range can pick 8 on wide-colour screens, for no gain here.
    static func rendererFormat(scale: CGFloat) -> UIGraphicsImageRendererFormat {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale > 0 ? scale : 1
        format.opaque = true
        format.preferredRange = .standard
        return format
    }

    /// The scale to render a screenshot at: the screen's, capped at `maxScale`.
    static func cappedScale(_ scale: CGFloat) -> CGFloat {
        min(scale > 0 ? scale : 1, maxScale)
    }

    /// `image` encoded as PNG and as JPEG, as `preferred(png:jpeg:)` picks. `original`, the bytes
    /// the image was decoded from, is sent instead when it is no bigger: it is already at the
    /// reporter's quality, and so an image that is already small isn't made bigger.
    static func preferredEncoding(of image: UIImage, original: Encoded? = nil) -> Encoded? {
        let chosen = preferred(
            png: image.pngData().map { Encoded(data: $0, format: .png) },
            jpeg: image.jpegData(compressionQuality: jpegCompressionQuality).map { Encoded(data: $0, format: .jpeg) }
        )
        guard let original else { return chosen }
        guard let chosen else { return original }
        return original.data.count <= chosen.data.count ? original : chosen
    }

    /// The PNG, unless the JPEG is clearly smaller. A near tie keeps lossless PNG, so plain UI
    /// doesn't trade sharp text for a few kilobytes, or flip format between captures.
    static func preferred(png: Encoded?, jpeg: Encoded?) -> Encoded? {
        guard let png else { return jpeg }
        guard let jpeg else { return png }
        return Double(jpeg.data.count) < Double(png.data.count) * jpegMaxSizeRelativeToPNG ? jpeg : png
    }

    /// `image` upright, opaque, and resized by `factor` (at most 1), ready to encode.
    ///
    /// An image that is already upright, opaque and not resized is returned as it is. Any other is
    /// redrawn over `background`, because JPEG has no transparency and transparent areas would come
    /// out black.
    static func prepared(_ image: UIImage, scaledBy factor: CGFloat = 1, background: UIColor = .white) -> UIImage {
        let factor = min(max(factor, 0), 1)
        if factor == 1, image.imageOrientation == .up, isOpaque(image) {
            return image
        }
        let pixelSize = CGSize(
            width: max(1, (image.size.width * image.scale * factor).rounded()),
            height: max(1, (image.size.height * image.scale * factor).rounded())
        )
        let bounds = CGRect(origin: .zero, size: pixelSize)
        let renderer = UIGraphicsImageRenderer(bounds: bounds, format: rendererFormat(scale: 1))
        return renderer.image { context in
            context.cgContext.interpolationQuality = .high
            background.setFill()
            context.fill(bounds)
            image.draw(in: bounds)
        }
    }

    /// An image picked from the photo library, encoded like a capture.
    ///
    /// It is shrunk to 2x when it is the size of a screenshot of `screen` and that screen is above
    /// 2x: the scale a picked image was taken at is otherwise unknown, and an iPad or 2x screenshot
    /// synced from another device must not be shrunk again. Any image is also shrunk so its longest
    /// edge is at most `maxPickedPixelDimension`, decoded at the smaller size so a camera photo
    /// never fills memory at full size. The picked bytes are sent when they are upright PNG or JPEG,
    /// no bigger than a new encoding, and not resized, with their metadata removed: a photo's
    /// EXIF holds where and when it was taken, and the camera.
    /// Data that ImageIO can't decode as an image is kept as it is, with the type the picker reported.
    static func pickedAttachment(
        data: Data,
        mimeType: String?,
        fileExtension: String?,
        screen: Screen? = nil
    ) -> BugReportAttachment {
        let keptAsPicked = BugReportAttachment(
            data: data,
            mimeType: mimeType ?? "application/octet-stream",
            filename: fileExtension.map { "attachment.\($0)" }
        )
        guard
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let pixelSize = storedPixelSize(of: source)
        else {
            return keptAsPicked
        }
        let longestEdge = max(pixelSize.width, pixelSize.height)
        let factor = min(
            downscaleFactor(forPixelSize: pixelSize, on: screen),
            maxPickedPixelDimension / longestEdge
        )

        if factor < 1 {
            // Decodes straight at the smaller size, upright.
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: max(1, (longestEdge * factor).rounded())
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return keptAsPicked
            }
            return preferredEncoding(of: prepared(UIImage(cgImage: cgImage)))?
                .attachment(filenameStem: "attachment") ?? keptAsPicked
        }

        guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else {
            return keptAsPicked
        }
        // Bytes with an orientation tag are stored sideways; a server that ignores the tag shows them rotated.
        let original = image.imageOrientation == .up
            ? recognizedFormat(of: data).flatMap { format in
                strippingMetadata(from: data, source: source, format: format).map { Encoded(data: $0, format: format) }
            }
            : nil
        return preferredEncoding(of: prepared(image), original: original)?
            .attachment(filenameStem: "attachment") ?? keptAsPicked
    }

    /// The first image's size in pixels as stored, before any orientation tag is applied.
    private static func storedPixelSize(of source: CGImageSource) -> CGSize? {
        guard
            CGImageSourceGetCount(source) > 0,
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
            let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
            width > 0, height > 0
        else {
            return nil
        }
        return CGSize(width: width, height: height)
    }

    /// The image's bytes without EXIF, GPS, IPTC, XMP or text metadata, and without recompressing it.
    /// Nil when they can't be removed, or any remain afterwards: the caller then encodes the image anew.
    static func strippingMetadata(from data: Data, source: CGImageSource, format: Encoded.Format) -> Data? {
        let stripped: Data? = switch format {
        // ImageIO keeps a PNG's eXIf and iTXt chunks whatever metadata it is given, so PNG is filtered by chunk.
        case .png: pngKeepingOnlyImageChunks(data)
        case .jpeg: jpegWithoutMetadata(from: source)
        }
        guard let stripped, !hasIdentifyingMetadata(stripped) else { return nil }
        return stripped
    }

    private static func jpegWithoutMetadata(from source: CGImageSource) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, "public.jpeg" as CFString, 1, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageDestinationMetadata: CGImageMetadataCreateMutable(),
            kCGImageDestinationMergeMetadata: false,
            kCGImageMetadataShouldExcludeGPS: true,
            kCGImageMetadataShouldExcludeXMP: true
        ]
        var error: Unmanaged<CFError>?
        guard CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, &error) else {
            error?.release()
            return nil
        }
        return output as Data
    }

    /// The PNG chunks that describe the pixels. Every other chunk, such as eXIf, tEXt, zTXt, iTXt
    /// (which holds XMP) and tIME, is dropped.
    private static let pngImageChunkTypes: Set<String> = [
        "IHDR", "PLTE", "IDAT", "IEND", "tRNS", "gAMA", "cHRM", "sRGB", "iCCP", "sBIT", "pHYs"
    ]

    /// `data` with only `pngImageChunkTypes` kept. Nil for an animated or malformed PNG.
    static func pngKeepingOnlyImageChunks(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        let signatureLength = 8
        guard recognizedFormat(of: data) == .png else { return nil }
        var output = Data(bytes[0..<signatureLength])
        var offset = signatureLength
        while offset + 12 <= bytes.count {
            let length = bytes[offset..<offset + 4].reduce(0) { $0 << 8 | Int($1) }
            let chunkEnd = offset + 12 + length
            guard chunkEnd <= bytes.count else { return nil }
            guard let type = String(bytes: bytes[offset + 4..<offset + 8], encoding: .ascii) else { return nil }
            // An animated PNG would lose its frames' control chunks; encode its first frame instead.
            if type == "acTL" { return nil }
            if pngImageChunkTypes.contains(type) {
                output.append(contentsOf: bytes[offset..<chunkEnd])
            }
            if type == "IEND" { return output }
            offset = chunkEnd
        }
        return nil
    }

    /// Whether ImageIO finds metadata in `data` beyond what describes the pixels: location, dates,
    /// camera, owner, text, IPTC or XMP.
    static func hasIdentifyingMetadata(_ data: Data) -> Bool {
        guard
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else {
            return true
        }
        let allowedKeys: [CFString: Set<CFString>] = [
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifPixelXDimension, kCGImagePropertyExifPixelYDimension, kCGImagePropertyExifColorSpace
            ],
            kCGImagePropertyTIFFDictionary: [
                kCGImagePropertyTIFFOrientation, kCGImagePropertyTIFFXResolution,
                kCGImagePropertyTIFFYResolution, kCGImagePropertyTIFFResolutionUnit
            ],
            kCGImagePropertyPNGDictionary: [
                kCGImagePropertyPNGGamma, kCGImagePropertyPNGInterlaceType, kCGImagePropertyPNGsRGBIntent,
                kCGImagePropertyPNGXPixelsPerMeter, kCGImagePropertyPNGYPixelsPerMeter, kCGImagePropertyPNGChromaticities
            ],
            kCGImagePropertyJFIFDictionary: [
                kCGImagePropertyJFIFVersion, kCGImagePropertyJFIFXDensity, kCGImagePropertyJFIFYDensity,
                kCGImagePropertyJFIFDensityUnit, kCGImagePropertyJFIFIsProgressive
            ]
        ]
        let deniedDictionaries: [CFString] = [
            kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary, kCGImagePropertyMakerAppleDictionary,
            kCGImagePropertyExifAuxDictionary
        ]
        if deniedDictionaries.contains(where: { properties[$0] != nil }) {
            return true
        }
        for (dictionaryKey, allowed) in allowedKeys {
            guard let dictionary = properties[dictionaryKey] as? [CFString: Any] else { continue }
            if !Set(dictionary.keys).isSubset(of: allowed) {
                return true
            }
        }
        return false
    }

    /// How much to shrink a picked image of `pixelSize` so it ends up at `maxScale`: only when it is
    /// the size of a screenshot of `screen`, in either orientation, and that screen is above `maxScale`.
    static func downscaleFactor(forPixelSize pixelSize: CGSize, on screen: Screen?) -> CGFloat {
        guard let screen, screen.scale > maxScale else { return 1 }
        func matches(_ width: CGFloat, _ height: CGFloat) -> Bool {
            abs(pixelSize.width - width) < 1 && abs(pixelSize.height - height) < 1
        }
        let isScreenshotOfScreen = matches(screen.pixelSize.width, screen.pixelSize.height)
            || matches(screen.pixelSize.height, screen.pixelSize.width)
        return isScreenshotOfScreen ? maxScale / screen.scale : 1
    }

    /// PNG or JPEG, judged by the first bytes, whatever type the data was labelled with.
    static func recognizedFormat(of data: Data) -> Encoded.Format? {
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return .png }
        if data.starts(with: [0xFF, 0xD8, 0xFF]) { return .jpeg }
        return nil
    }

    private static func isOpaque(_ image: UIImage) -> Bool {
        guard let alphaInfo = image.cgImage?.alphaInfo else { return false }
        return [.none, .noneSkipFirst, .noneSkipLast].contains(alphaInfo)
    }
}
