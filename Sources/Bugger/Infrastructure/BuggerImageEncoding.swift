import UIKit

/// How Bugger encodes the screenshots it makes or loads: JPEG at full resolution.
///
/// A full-screen PNG of an app showing photos or artwork can be several megabytes, which is slow to
/// upload on a phone connection. JPEG at this quality is much smaller and keeps UI text readable.
enum BuggerImageEncoding {
    static let jpegCompressionQuality: CGFloat = 0.85
    static let mimeType = "image/jpeg"
    static let fileExtension = "jpg"

    /// `image` as JPEG at its full pixel size, upright.
    ///
    /// JPEG has no transparency, so the image is drawn over `background` first; otherwise
    /// transparent areas would come out black.
    static func jpegData(from image: UIImage, background: UIColor = .white) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = true
        let bounds = CGRect(origin: .zero, size: image.size)
        let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
        return renderer.jpegData(withCompressionQuality: jpegCompressionQuality) { context in
            background.setFill()
            context.fill(bounds)
            image.draw(in: bounds)
        }
    }

    /// A screenshot picked from the photo library, re-encoded as JPEG. Data that UIKit can't decode
    /// as an image is kept as it is, with the type the picker reported.
    static func pickedAttachment(data: Data, mimeType: String?, fileExtension: String?) -> BugReportAttachment {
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
}
