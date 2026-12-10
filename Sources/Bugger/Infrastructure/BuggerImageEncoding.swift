import UIKit

/// How Bugger encodes the screenshots it makes or loads, so they upload quickly from a phone.
///
/// - Screenshots are capped at 2 pixels per point. A 3x screenshot has more than twice the pixels of a
///   2x one, and 2x keeps UI text sharp.
/// - Each screenshot is encoded as both PNG and JPEG, and the smaller is sent. Plain UI usually stays a
///   lossless PNG; screens full of photos or artwork, where PNG runs to several megabytes, go as JPEG.
enum BuggerImageEncoding {
    static let maxScale: CGFloat = 2
    static let jpegCompressionQuality: CGFloat = 0.85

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

    /// `image` encoded as PNG and as JPEG, whichever is smaller. `original` is a third candidate,
    /// for bytes the image was decoded from, so an image that is already small isn't made bigger.
    static func smallestEncoding(of image: UIImage, original: Encoded? = nil) -> Encoded? {
        let candidates = [
            original,
            image.pngData().map { Encoded(data: $0, format: .png) },
            image.jpegData(compressionQuality: jpegCompressionQuality).map { Encoded(data: $0, format: .jpeg) },
        ].compactMap { $0 }
        return candidates.min { $0.data.count < $1.data.count }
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

    /// A screenshot picked from the photo library, resized by `factor` and sent as whichever is
    /// smallest: PNG, JPEG, or the picked bytes when they are already PNG or JPEG at that size.
    /// Data that UIKit can't decode as an image is kept as it is, with the type the picker reported.
    static func pickedAttachment(
        data: Data,
        mimeType: String?,
        fileExtension: String?,
        scaledBy factor: CGFloat = 1
    ) -> BugReportAttachment {
        guard
            let image = UIImage(data: data),
            image.size.width > 0,
            image.size.height > 0,
            let encoded = smallestEncoding(
                of: prepared(image, scaledBy: factor),
                original: factor >= 1 ? recognizedFormat(of: data).map { Encoded(data: data, format: $0) } : nil
            )
        else {
            return BugReportAttachment(
                data: data,
                mimeType: mimeType ?? "application/octet-stream",
                filename: fileExtension.map { "attachment.\($0)" }
            )
        }
        return encoded.attachment(filenameStem: "attachment")
    }

    /// How much to shrink a screenshot taken on a screen with `screenScale`, so it ends up at `maxScale`.
    static func downscaleFactor(forScreenScale screenScale: CGFloat) -> CGFloat {
        screenScale > maxScale ? maxScale / screenScale : 1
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
