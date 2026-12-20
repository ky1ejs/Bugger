import XCTest
import ImageIO
import UIKit
import UniformTypeIdentifiers
@testable import Bugger

final class BuggerImageEncodingTests: XCTestCase {
    func testSharpEdgedImageIsSentAsPNG() throws {
        let image = makeStripedImage(width: 400, height: 400)

        let encoded = try XCTUnwrap(BuggerImageEncoding.preferredEncoding(of: image))

        XCTAssertEqual(encoded.format, .png)
        XCTAssertEqual(BuggerImageEncoding.recognizedFormat(of: encoded.data), .png)
        XCTAssertEqual(encoded.attachment(filenameStem: "screenshot").filename, "screenshot.png")
        XCTAssertEqual(encoded.mimeType, "image/png")
    }

    func testPhotoLikeImageIsSentAsJPEG() throws {
        let image = makePhotoLikeImage(width: 300, height: 300)

        let encoded = try XCTUnwrap(BuggerImageEncoding.preferredEncoding(of: image))

        XCTAssertEqual(encoded.format, .jpeg)
        XCTAssertEqual(BuggerImageEncoding.recognizedFormat(of: encoded.data), .jpeg)
        XCTAssertEqual(encoded.attachment(filenameStem: "screenshot").filename, "screenshot.jpg")
        XCTAssertEqual(encoded.mimeType, "image/jpeg")
        XCTAssertLessThan(encoded.data.count, try XCTUnwrap(image.pngData()).count)
    }

    func testRotatedImageIsPreparedUpright() throws {
        // 40x80 pixels stored sideways, with EXIF orientation 6: displayed as 80x40.
        let stored = makeImage(size: CGSize(width: 40, height: 80), scale: 1, color: .green)
        let rotatedJPEG = try jpegData(of: stored, exifOrientation: 6)
        let image = try XCTUnwrap(UIImage(data: rotatedJPEG))
        XCTAssertEqual(image.imageOrientation, .right)

        let prepared = BuggerImageEncoding.prepared(image)

        XCTAssertEqual(prepared.imageOrientation, .up)
        XCTAssertEqual(prepared.cgImage?.width, 80)
        XCTAssertEqual(prepared.cgImage?.height, 40)
    }

    func testTransparentAreasBecomeTheBackground() throws {
        let image = makeImage(size: CGSize(width: 20, height: 20), scale: 1, color: .clear)

        let prepared = BuggerImageEncoding.prepared(image)
        let data = try XCTUnwrap(prepared.jpegData(compressionQuality: 0.85))

        let pixel = try centerPixel(of: data)
        XCTAssertGreaterThan(pixel.red, 240)
        XCTAssertGreaterThan(pixel.green, 240)
        XCTAssertGreaterThan(pixel.blue, 240)
    }

    func testScaleIsCappedAtTwo() {
        XCTAssertEqual(BuggerImageEncoding.cappedScale(3), 2)
        XCTAssertEqual(BuggerImageEncoding.cappedScale(2), 2)
        XCTAssertEqual(BuggerImageEncoding.cappedScale(1), 1)
    }

    func testJPEGIsSentOnlyWhenClearlySmaller() {
        let png = BuggerImageEncoding.Encoded(data: Data(count: 1000), format: .png)
        let nearTie = BuggerImageEncoding.Encoded(data: Data(count: 800), format: .jpeg)
        let clearlySmaller = BuggerImageEncoding.Encoded(data: Data(count: 700), format: .jpeg)

        XCTAssertEqual(BuggerImageEncoding.preferred(png: png, jpeg: nearTie), png)
        XCTAssertEqual(BuggerImageEncoding.preferred(png: png, jpeg: clearlySmaller), clearlySmaller)
        XCTAssertEqual(BuggerImageEncoding.preferred(png: nil, jpeg: nearTie), nearTie)
        XCTAssertEqual(BuggerImageEncoding.preferred(png: png, jpeg: nil), png)
    }

    func testPickIsShrunkOnlyWhenItIsAScreenshotOfThisScreen() {
        let iPhone3x = BuggerImageEncoding.Screen(pixelSize: CGSize(width: 1179, height: 2556), scale: 3)
        let iPad2x = BuggerImageEncoding.Screen(pixelSize: CGSize(width: 2064, height: 2752), scale: 2)

        XCTAssertEqual(
            BuggerImageEncoding.downscaleFactor(forPixelSize: CGSize(width: 1179, height: 2556), on: iPhone3x),
            2.0 / 3.0,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            BuggerImageEncoding.downscaleFactor(forPixelSize: CGSize(width: 2556, height: 1179), on: iPhone3x),
            2.0 / 3.0,
            accuracy: 0.0001
        )
        // An iPad screenshot synced to a 3x iPhone, and any pick on a 2x screen, keep their size.
        XCTAssertEqual(BuggerImageEncoding.downscaleFactor(forPixelSize: CGSize(width: 2064, height: 2752), on: iPhone3x), 1)
        XCTAssertEqual(BuggerImageEncoding.downscaleFactor(forPixelSize: CGSize(width: 2064, height: 2752), on: iPad2x), 1)
        XCTAssertEqual(BuggerImageEncoding.downscaleFactor(forPixelSize: CGSize(width: 1179, height: 2556), on: nil), 1)
    }

    func testPickedScreenshotIsShrunkToTwoX() throws {
        let png = try XCTUnwrap(makeImage(size: CGSize(width: 300, height: 600), scale: 1, color: .blue).pngData())

        let attachment = BuggerImageEncoding.pickedAttachment(
            data: png,
            mimeType: "image/png",
            fileExtension: "png",
            screen: BuggerImageEncoding.Screen(pixelSize: CGSize(width: 600, height: 300), scale: 3)
        )

        let decoded = try XCTUnwrap(UIImage(data: attachment.data)?.cgImage)
        XCTAssertEqual(decoded.width, 200)
        XCTAssertEqual(decoded.height, 400)
        let format = try XCTUnwrap(BuggerImageEncoding.recognizedFormat(of: attachment.data))
        XCTAssertEqual(attachment.filename, format == .png ? "attachment.png" : "attachment.jpg")
    }

    func testPickFromAnotherScreenKeepsItsSize() throws {
        let png = try XCTUnwrap(makeImage(size: CGSize(width: 300, height: 600), scale: 1, color: .blue).pngData())

        let attachment = BuggerImageEncoding.pickedAttachment(
            data: png,
            mimeType: "image/png",
            fileExtension: "png",
            screen: BuggerImageEncoding.Screen(pixelSize: CGSize(width: 1179, height: 2556), scale: 3)
        )

        let decoded = try XCTUnwrap(UIImage(data: attachment.data)?.cgImage)
        XCTAssertEqual(decoded.width, 300)
        XCTAssertEqual(decoded.height, 600)
    }

    func testRotatedPickIsSentUpright() throws {
        // 40x80 pixels stored sideways, with EXIF orientation 6: displayed as 80x40.
        let stored = makeImage(size: CGSize(width: 40, height: 80), scale: 1, color: .green)
        let rotatedJPEG = try jpegData(of: stored, exifOrientation: 6)

        let attachment = BuggerImageEncoding.pickedAttachment(data: rotatedJPEG, mimeType: "image/jpeg", fileExtension: "jpg")

        XCTAssertNotEqual(attachment.data, rotatedJPEG)
        let sent = try XCTUnwrap(UIImage(data: attachment.data))
        XCTAssertEqual(sent.imageOrientation, .up)
        XCTAssertEqual(sent.cgImage?.width, 80)
        XCTAssertEqual(sent.cgImage?.height, 40)
    }

    func testPickIsNeverMadeBigger() throws {
        let photo = makePhotoLikeImage(width: 200, height: 200)
        for original in [try XCTUnwrap(photo.pngData()), try jpegData(of: photo, exifOrientation: 1)] {
            let attachment = BuggerImageEncoding.pickedAttachment(data: original, mimeType: nil, fileExtension: nil)

            XCTAssertLessThanOrEqual(attachment.data.count, original.count)
            let format = try XCTUnwrap(BuggerImageEncoding.recognizedFormat(of: attachment.data))
            XCTAssertEqual(attachment.mimeType, format == .png ? "image/png" : "image/jpeg")
        }
    }

    func testLargePhotoIsShrunkToTheMaximumEdge() throws {
        // Stored 3200x1600 sideways (EXIF orientation 6), so displayed as 1600x3200.
        let stored = makeImage(size: CGSize(width: 3200, height: 1600), scale: 1, color: .orange)
        let jpeg = try jpegData(of: stored, exifOrientation: 6)

        let attachment = BuggerImageEncoding.pickedAttachment(data: jpeg, mimeType: "image/jpeg", fileExtension: "jpg")

        let sent = try XCTUnwrap(UIImage(data: attachment.data))
        XCTAssertEqual(sent.imageOrientation, .up)
        XCTAssertEqual(sent.cgImage?.width, 1536)
        XCTAssertEqual(sent.cgImage?.height, 3072)
        XCTAssertNotNil(BuggerImageEncoding.recognizedFormat(of: attachment.data))
    }

    func testPickedScreenshotOfTheLargestIPadKeepsItsSize() throws {
        let png = try XCTUnwrap(makeImage(size: CGSize(width: 2064, height: 2752), scale: 1, color: .blue).pngData())

        let attachment = BuggerImageEncoding.pickedAttachment(data: png, mimeType: "image/png", fileExtension: "png")

        let decoded = try XCTUnwrap(UIImage(data: attachment.data)?.cgImage)
        XCTAssertEqual(decoded.width, 2064)
        XCTAssertEqual(decoded.height, 2752)
    }

    func testPickedPhotoIsSentWithoutLocationOrCameraMetadata() throws {
        let photo = makePhotoLikeImage(width: 200, height: 200)
        let original = try jpegData(of: photo, exifOrientation: 1, extraProperties: Self.identifyingProperties)
        XCTAssertNotNil(try properties(of: original)[kCGImagePropertyGPSDictionary])

        let attachment = BuggerImageEncoding.pickedAttachment(data: original, mimeType: "image/jpeg", fileExtension: "jpg")

        let sent = try properties(of: attachment.data)
        XCTAssertNil(sent[kCGImagePropertyGPSDictionary])
        XCTAssertNil((sent[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal])
        XCTAssertNil((sent[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel])
        XCTAssertLessThanOrEqual(attachment.data.count, original.count)
        XCTAssertFalse(BuggerImageEncoding.hasIdentifyingMetadata(attachment.data))
        // The original's pixels stay usable without recompressing, once its metadata is gone.
        let source = try XCTUnwrap(CGImageSourceCreateWithData(original as CFData, nil))
        XCTAssertNotNil(BuggerImageEncoding.strippingMetadata(from: original, source: source, format: .jpeg))
    }

    func testPickedPNGIsSentWithoutLocationOrCameraMetadata() throws {
        let image = makeStripedImage(width: 400, height: 300)
        let original = try imageData(of: image, type: .png, properties: Self.identifyingProperties)
        XCTAssertNotNil(try properties(of: original)[kCGImagePropertyGPSDictionary])

        let attachment = BuggerImageEncoding.pickedAttachment(data: original, mimeType: "image/png", fileExtension: "png")

        XCTAssertEqual(BuggerImageEncoding.recognizedFormat(of: attachment.data), .png)
        XCTAssertFalse(BuggerImageEncoding.hasIdentifyingMetadata(attachment.data))
        let sent = try properties(of: attachment.data)
        XCTAssertNil(sent[kCGImagePropertyGPSDictionary])
        XCTAssertNil(sent[kCGImagePropertyIPTCDictionary])
        XCTAssertNil((sent[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifBodySerialNumber])
        XCTAssertNil((sent[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel])
        XCTAssertEqual(UIImage(data: attachment.data)?.cgImage?.width, 400)
    }

    func testPNGWithoutMetadataKeepsItsPixelChunks() throws {
        let original = try XCTUnwrap(makeStripedImage(width: 64, height: 64).pngData())

        let stripped = try XCTUnwrap(BuggerImageEncoding.pngKeepingOnlyImageChunks(original))

        XCTAssertFalse(BuggerImageEncoding.hasIdentifyingMetadata(stripped))
        XCTAssertEqual(UIImage(data: stripped)?.cgImage?.width, 64)
        XCTAssertLessThanOrEqual(stripped.count, original.count)
    }

    func testMalformedPNGIsNotKeptAsPicked() {
        let truncated = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 0x49, 0x48])

        XCTAssertNil(BuggerImageEncoding.pngKeepingOnlyImageChunks(truncated))
    }

    func testPickedDataThatIsNotAnImageIsKept() {
        let data = Data("not-an-image".utf8)

        let attachment = BuggerImageEncoding.pickedAttachment(data: data, mimeType: "video/mp4", fileExtension: "mp4")

        XCTAssertEqual(attachment.data, data)
        XCTAssertEqual(attachment.mimeType, "video/mp4")
        XCTAssertEqual(attachment.filename, "attachment.mp4")
    }

    // MARK: - Helpers

    private func makeImage(size: CGSize, scale: CGFloat, color: UIColor) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    /// One-pixel black and white stripes: tiny as PNG, costly as JPEG.
    private func makeStripedImage(width: Int, height: Int) -> UIImage {
        let size = CGSize(width: width, height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.black.setFill()
            for x in stride(from: 0, to: width, by: 2) {
                context.fill(CGRect(x: x, y: 0, width: 1, height: height))
            }
        }
    }

    /// A smooth gradient with grain, which compresses like a photo: badly as PNG, well as JPEG.
    private func makePhotoLikeImage(width: Int, height: Int) -> UIImage {
        var generator = SeededGenerator(seed: 42)
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let index = (y * width + x) * 4
                let grain = Int.random(in: -12...12, using: &generator)
                pixels[index] = UInt8(clamping: x * 255 / width + grain)
                pixels[index + 1] = UInt8(clamping: y * 255 / height + grain)
                pixels[index + 2] = UInt8(clamping: 128 + grain)
            }
        }
        let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        return UIImage(cgImage: context.makeImage()!)
    }

    private func jpegData(of image: UIImage, exifOrientation: Int, extraProperties: [CFString: Any] = [:]) throws -> Data {
        let cgImage = try XCTUnwrap(image.cgImage)
        let output = NSMutableData()
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        )
        var properties = extraProperties
        properties[kCGImagePropertyOrientation] = exifOrientation
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return output as Data
    }

    private static var identifyingProperties: [CFString: Any] {
        [
        kCGImagePropertyGPSDictionary: [
            kCGImagePropertyGPSLatitude: 51.5,
            kCGImagePropertyGPSLatitudeRef: "N",
            kCGImagePropertyGPSLongitude: 0.12,
            kCGImagePropertyGPSLongitudeRef: "W"
        ],
        kCGImagePropertyExifDictionary: [
            kCGImagePropertyExifDateTimeOriginal: "2026:12:01 09:30:00",
            kCGImagePropertyExifBodySerialNumber: "SERIAL123",
            kCGImagePropertyExifCameraOwnerName: "Jane Doe"
        ],
        kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "iPhone 17 Pro", kCGImagePropertyTIFFArtist: "Jane Doe"],
        kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCByline: ["Jane Doe"]]
        ]
    }

    private func imageData(of image: UIImage, type: UTType, properties: [CFString: Any]) throws -> Data {
        let cgImage = try XCTUnwrap(image.cgImage)
        let output = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return output as Data
    }

    private func properties(of data: Data) throws -> [CFString: Any] {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        return try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    }

    private func centerPixel(of data: Data) throws -> (red: UInt8, green: UInt8, blue: UInt8) {
        let image = try XCTUnwrap(UIImage(data: data)?.cgImage)
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(
            data: &bytes,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: -image.width / 2, y: -image.height / 2, width: image.width, height: image.height))
        return (bytes[0], bytes[1], bytes[2])
    }
}

/// SplitMix64, so the grain in test images is the same on every run.
private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
