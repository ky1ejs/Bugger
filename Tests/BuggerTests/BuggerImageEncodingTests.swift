import XCTest
import ImageIO
import UIKit
import UniformTypeIdentifiers
@testable import Bugger

final class BuggerImageEncodingTests: XCTestCase {
    func testSharpEdgedImageIsSentAsPNG() throws {
        let image = makeStripedImage(width: 400, height: 400)

        let encoded = try XCTUnwrap(BuggerImageEncoding.smallestEncoding(of: image))

        XCTAssertEqual(encoded.format, .png)
        XCTAssertEqual(BuggerImageEncoding.recognizedFormat(of: encoded.data), .png)
        XCTAssertEqual(encoded.attachment(filenameStem: "screenshot").filename, "screenshot.png")
        XCTAssertEqual(encoded.mimeType, "image/png")
    }

    func testPhotoLikeImageIsSentAsJPEG() throws {
        let image = makePhotoLikeImage(width: 300, height: 300)

        let encoded = try XCTUnwrap(BuggerImageEncoding.smallestEncoding(of: image))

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
        XCTAssertEqual(BuggerImageEncoding.downscaleFactor(forScreenScale: 3), 2.0 / 3.0, accuracy: 0.0001)
        XCTAssertEqual(BuggerImageEncoding.downscaleFactor(forScreenScale: 2), 1)
        XCTAssertEqual(BuggerImageEncoding.downscaleFactor(forScreenScale: 1), 1)
    }

    func testPickedScreenshotIsShrunkToTwoX() throws {
        let png = try XCTUnwrap(makeImage(size: CGSize(width: 300, height: 600), scale: 1, color: .blue).pngData())

        let attachment = BuggerImageEncoding.pickedAttachment(
            data: png,
            mimeType: "image/png",
            fileExtension: "png",
            scaledBy: BuggerImageEncoding.downscaleFactor(forScreenScale: 3)
        )

        let decoded = try XCTUnwrap(UIImage(data: attachment.data)?.cgImage)
        XCTAssertEqual(decoded.width, 200)
        XCTAssertEqual(decoded.height, 400)
        let format = try XCTUnwrap(BuggerImageEncoding.recognizedFormat(of: attachment.data))
        XCTAssertEqual(attachment.filename, format == .png ? "attachment.png" : "attachment.jpg")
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
        var generator = SystemRandomNumberGenerator()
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

    private func jpegData(of image: UIImage, exifOrientation: Int) throws -> Data {
        let cgImage = try XCTUnwrap(image.cgImage)
        let output = NSMutableData()
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        )
        let properties = [kCGImagePropertyOrientation: exifOrientation] as CFDictionary
        CGImageDestinationAddImage(destination, cgImage, properties)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return output as Data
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
