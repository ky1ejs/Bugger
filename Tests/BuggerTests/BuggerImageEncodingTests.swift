import XCTest
import ImageIO
import UIKit
import UniformTypeIdentifiers
@testable import Bugger

final class BuggerImageEncodingTests: XCTestCase {
    func testJPEGKeepsFullPixelSize() throws {
        let image = makeImage(size: CGSize(width: 100, height: 200), scale: 3, color: .red)

        let data = BuggerImageEncoding.jpegData(from: image)

        XCTAssertEqual(Array(data.prefix(3)), [0xFF, 0xD8, 0xFF])
        let decoded = try XCTUnwrap(UIImage(data: data)?.cgImage)
        XCTAssertEqual(decoded.width, 300)
        XCTAssertEqual(decoded.height, 600)
    }

    func testRotatedImageIsEncodedUpright() throws {
        // 40x80 pixels stored sideways, with EXIF orientation 6: displayed as 80x40.
        let stored = makeImage(size: CGSize(width: 40, height: 80), scale: 1, color: .green)
        let rotatedJPEG = try jpegData(of: stored, exifOrientation: 6)
        let image = try XCTUnwrap(UIImage(data: rotatedJPEG))
        XCTAssertEqual(image.imageOrientation, .right)

        let data = BuggerImageEncoding.jpegData(from: image)

        let decoded = try XCTUnwrap(UIImage(data: data))
        XCTAssertEqual(decoded.imageOrientation, .up)
        XCTAssertEqual(decoded.cgImage?.width, 80)
        XCTAssertEqual(decoded.cgImage?.height, 40)
    }

    func testTransparentAreasBecomeTheBackground() throws {
        let image = makeImage(size: CGSize(width: 20, height: 20), scale: 1, color: .clear)

        let data = BuggerImageEncoding.jpegData(from: image)

        let pixel = try centerPixel(of: data)
        XCTAssertGreaterThan(pixel.red, 240)
        XCTAssertGreaterThan(pixel.green, 240)
        XCTAssertGreaterThan(pixel.blue, 240)
    }

    func testPickedImageIsReencodedAsJPEG() throws {
        let png = try XCTUnwrap(makeImage(size: CGSize(width: 40, height: 80), scale: 1, color: .blue).pngData())

        let attachment = BuggerImageEncoding.pickedAttachment(data: png, mimeType: "image/png", fileExtension: "png")

        XCTAssertEqual(attachment.mimeType, "image/jpeg")
        XCTAssertEqual(attachment.filename, "attachment.jpg")
        let decoded = try XCTUnwrap(UIImage(data: attachment.data)?.cgImage)
        XCTAssertEqual(decoded.width, 40)
        XCTAssertEqual(decoded.height, 80)
    }

    func testPickedJPEGIsKeptAsItIs() throws {
        let jpeg = try jpegData(of: makeImage(size: CGSize(width: 40, height: 80), scale: 1, color: .blue), exifOrientation: 1)

        let attachment = BuggerImageEncoding.pickedAttachment(data: jpeg, mimeType: "image/jpeg", fileExtension: "jpeg")

        XCTAssertEqual(attachment.data, jpeg)
        XCTAssertEqual(attachment.mimeType, "image/jpeg")
        XCTAssertEqual(attachment.filename, "attachment.jpg")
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
