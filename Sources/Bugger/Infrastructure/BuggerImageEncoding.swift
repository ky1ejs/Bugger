import UIKit

/// How Bugger encodes the screenshots it makes or loads: JPEG at full resolution.
///
/// A full-screen PNG of an app showing photos or artwork can be several megabytes, which is slow to
/// upload on a phone connection. JPEG at this quality is much smaller on such screens and keeps
/// UI text readable.
enum BuggerImageEncoding {
    static let jpegCompressionQuality: CGFloat = 0.85
    static let mimeType = "image/jpeg"
    static let fileExtension = "jpg"

    /// A renderer format for screenshots: opaque, sRGB, at `scale`. sRGB keeps the bitmap at
    /// 4 bytes a pixel; the default range can pick 8 on wide-colour screens, for no gain in a JPEG.
    static func rendererFormat(scale: CGFloat) -> UIGraphicsImageRendererFormat {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale > 0 ? scale : 1
        format.opaque = true
        format.preferredRange = .standard
        return format
    }

    /// `image` as JPEG at its full pixel size, upright.
    ///
    /// An upright image with no alpha is encoded as it is. Any other is redrawn first: upright, and
    /// over `background`, because JPEG has no transparency and transparent areas would come out black.
    static func jpegData(from image: UIImage, background: UIColor = .white) -> Data {
        if image.imageOrientation == .up,
           let alphaInfo = image.cgImage?.alphaInfo,
           [.none, .noneSkipFirst, .noneSkipLast].contains(alphaInfo),
           let data = image.jpegData(compressionQuality: jpegCompressionQuality) {
            return data
        }
        let bounds = CGRect(origin: .zero, size: image.size)
        let renderer = UIGraphicsImageRenderer(bounds: bounds, format: rendererFormat(scale: image.scale))
        return renderer.jpegData(withCompressionQuality: jpegCompressionQuality) { context in
            background.setFill()
            context.fill(bounds)
            image.draw(in: bounds)
        }
    }

    /// A screenshot picked from the photo library. A JPEG is kept as it is, so it isn't compressed
    /// twice. Any other image, usually a PNG screenshot, is re-encoded as JPEG. Data that UIKit can't
    /// decode as an image is kept as it is, with the type the picker reported.
    static func pickedAttachment(data: Data, mimeType: String?, fileExtension: String?) -> BugReportAttachment {
        if isJPEG(data) {
            return BugReportAttachment(data: data, mimeType: Self.mimeType, filename: "attachment.\(Self.fileExtension)")
        }
        guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else {
            return BugReportAttachment(
                data: data,
                mimeType: mimeType ?? "application/octet-stream",
                filename: fileExtension.map { "attachment.\($0)" }
            )
        }
        return BugReportAttachment(
            data: jpegData(from: image),
            mimeType: Self.mimeType,
            filename: "attachment.\(Self.fileExtension)"
        )
    }

    /// True when `data` starts with JPEG's signature, whatever type it was labelled with.
    static func isJPEG(_ data: Data) -> Bool {
        data.starts(with: [0xFF, 0xD8, 0xFF])
    }
}
