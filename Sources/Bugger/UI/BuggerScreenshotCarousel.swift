import ImageIO
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import UIKit

@MainActor
struct BuggerScreenshotCarousel: View {
    @Bindable
    var viewModel: BuggerScreenshotCarouselViewModel

    @State private var selection: [PhotosPickerItem] = []
    @State private var isLoading = false
    @State private var annotationTarget: BuggerScreenshotAnnotationTarget?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                addTile
                ForEach(viewModel.items) { item in
                    BuggerScreenshotThumbnail(
                        data: item.data,
                        thumbnail: item.thumbnail,
                        onDelete: { viewModel.remove(item.id) },
                        onTap: item.isAnnotatable ? { openAnnotation(for: item) } : nil
                    )
                }
            }
            .padding(.vertical, 4)
        }
        .frame(height: 200)
        .sheet(item: $annotationTarget) { target in
            BuggerScreenshotAnnotationSheet(
                image: target.image,
                onCancel: {
                    annotationTarget = nil
                },
                onApply: { image in
                    Task { await viewModel.replaceAnnotatedImage(for: target.id, with: image) }
                    annotationTarget = nil
                }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.hidden)
        }
    }

    @MainActor
    @ViewBuilder
    private var addTile: some View {
        switch viewModel.source.mode {
        case .photoLibrary(let matching, let library):
            let addTileView =
            AddScreenshotTile(title: viewModel.source.addTitle, isLoading: isLoading)
            PhotosPicker(
                selection: $selection,
                matching: matching,
                photoLibrary: library
            ) {
                addTileView
            }
            .onChange(of: selection, { @MainActor _, newItems in
                guard !newItems.isEmpty else { return }
                Task { @MainActor in
                    await loadFromPicker(newItems)
                }
            })
        case .attachedOnly:
            EmptyView()
        case .manual:
            let addTitle = viewModel.source.addTitle
            let loading = isLoading
            Button {
                Task { @MainActor in
                    await loadFromManual()
                }
            } label: {
                AddScreenshotTile(title: addTitle, isLoading: loading)
            }
            .buttonStyle(.plain)
        }
    }

    private func loadFromPicker(_ items: [PhotosPickerItem]) async {
        await MainActor.run { isLoading = true }
        let attachments = await viewModel.loadFromPicker(items)
        await MainActor.run {
            viewModel.add(attachments)
            selection = []
            isLoading = false
        }
    }

    private func loadFromManual() async {
        await MainActor.run { isLoading = true }
        let attachments = await viewModel.loadFromManual()
        await MainActor.run {
            viewModel.add(attachments)
            isLoading = false
        }
    }

    private func openAnnotation(for item: BuggerScreenshotItem) {
        guard item.isAnnotatable, let image = item.decodedImage else {
            return
        }
        annotationTarget = BuggerScreenshotAnnotationTarget(id: item.id, image: image)
    }
}

@Observable
@MainActor
/// UI-bound state; conformance to Sendable is unchecked by design.
final class BuggerScreenshotCarouselViewModel: BuggerReportProviding, ScreenshotProviding, SectionTitleProviding, @unchecked Sendable {
    let sectionTitle = "Screenshots"
    let source: BuggerScreenshotSource

    var items: [BuggerScreenshotItem] = []
    /// True once the reporter added, removed or annotated a screenshot.
    private(set) var hasChanges = false

    init(source: BuggerScreenshotSource = .photoLibrary, initialAttachments: [BugReportAttachment] = []) {
        self.source = source
        self.items = initialAttachments.map(Self.makeItem)
    }

    @MainActor
    func add(_ attachments: [BugReportAttachment]) {
        let newItems = attachments.map(Self.makeItem)
        if !newItems.isEmpty {
            hasChanges = true
        }
        withAnimation(.snappy) {
            items.append(contentsOf: newItems)
        }
    }

    @MainActor
    func remove(_ id: UUID) {
        hasChanges = true
        withAnimation(.snappy) {
            items.removeAll { $0.id == id }
        }
    }

    /// Replaces a screenshot with its annotated version. The image is encoded off the main actor,
    /// as encoding a full-size screenshot twice can take long enough to stall the UI.
    @MainActor
    @discardableResult
    func replaceAnnotatedImage(for id: UUID, with image: UIImage) async -> Bool {
        let result = await Task.detached(priority: .userInitiated) {
            BuggerImageEncoding.preferredEncoding(of: BuggerImageEncoding.prepared(image)).map {
                (encoded: $0, thumbnail: Self.makeThumbnail(from: $0.data))
            }
        }.value
        // The screenshot may have been removed while it was encoding.
        guard let result, let index = items.firstIndex(where: { $0.id == id }) else {
            return false
        }

        let current = items[index]
        let updatedAttachment = result.encoded.attachment(
            id: current.attachment.id,
            filenameStem: Self.annotatedFilenameStem(from: current.attachment.filename)
        )
        hasChanges = true
        items[index] = BuggerScreenshotItem(
            id: current.id,
            attachment: updatedAttachment,
            thumbnail: result.thumbnail
        )
        return true
    }

    func apply(to draft: BuggerReportDraft) async throws -> BuggerReportDraft {
        var draft = draft
        draft.attachments = items.map(\.attachment)
        return draft
    }

    func capture() async throws -> [BugReportAttachment] {
        items.map(\.attachment)
    }

    func loadFromPicker(_ items: [PhotosPickerItem]) async -> [BugReportAttachment] {
        await source.loadFromPicker(items)
    }

    func loadFromManual() async -> [BugReportAttachment] {
        await source.loadFromManual()
    }

    private static func makeItem(_ attachment: BugReportAttachment) -> BuggerScreenshotItem {
        BuggerScreenshotItem(
            attachment: attachment,
            thumbnail: makeThumbnail(from: attachment.data)
        )
    }

    private nonisolated static func makeThumbnail(from data: Data, maxPixelSize: CGFloat = 320) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]

        guard
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else {
            return nil
        }

        return UIImage(cgImage: cgImage)
    }

    private static func annotatedFilenameStem(from originalFilename: String?) -> String {
        guard
            let originalFilename,
            !originalFilename.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return "attachment-annotated"
        }

        let trimmed = originalFilename.trimmingCharacters(in: .whitespacesAndNewlines)
        let stem: String
        if let dotIndex = trimmed.lastIndex(of: "."), dotIndex != trimmed.startIndex {
            stem = String(trimmed[..<dotIndex])
        } else {
            stem = trimmed
        }
        return "\(stem)-annotated"
    }
}

struct BuggerScreenshotItem: Identifiable {
    let id: UUID
    let attachment: BugReportAttachment
    let thumbnail: UIImage?
    /// Decoded once here, not on every render: a full-screen image takes noticeable time to decode.
    let decodedImage: UIImage?

    var data: Data {
        attachment.data
    }

    init(id: UUID = UUID(), attachment: BugReportAttachment, thumbnail: UIImage?) {
        self.id = id
        self.attachment = attachment
        self.thumbnail = thumbnail
        self.decodedImage = attachment.mimeType.lowercased().hasPrefix("image/")
            ? UIImage(data: attachment.data)
            : nil
    }

    var isImageMimeType: Bool {
        attachment.mimeType.lowercased().hasPrefix("image/")
    }

    var isAnnotatable: Bool {
        isImageMimeType && decodedImage != nil
    }
}

struct BuggerScreenshotSource {
    enum Mode {
        case photoLibrary(matching: PHPickerFilter, library: PHPhotoLibrary)
        case manual
        /// No "Add" tile: only the screenshots passed in.
        case attachedOnly
    }

    let mode: Mode
    let addTitle: String
    let loadFromPicker: ([PhotosPickerItem]) async -> [BugReportAttachment]
    let loadFromManual: () async -> [BugReportAttachment]
}

extension BuggerScreenshotSource {
    static var attachedOnly: BuggerScreenshotSource {
        BuggerScreenshotSource(
            mode: .attachedOnly,
            addTitle: "",
            loadFromPicker: { _ in [] },
            loadFromManual: { [] }
        )
    }

    static var photoLibrary: BuggerScreenshotSource {
        BuggerScreenshotSource(
            mode: .photoLibrary(matching: .images, library: .shared()),
            addTitle: "Add",
            loadFromPicker: { items in
                // Screenshots taken on this device are shrunk to 2x like a capture, and photos to
                // `BuggerImageEncoding.maxPickedPixelDimension`.
                let screen = await MainActor.run { BuggerScreenCapture.currentScreen() }
                var attachments: [BugReportAttachment] = []
                for item in items {
                    if let itemData = try? await item.loadTransferable(type: Data.self) {
                        let contentType = item.supportedContentTypes.first
                        // Frees each decoded image before the next, when several are picked.
                        let attachment = autoreleasepool {
                            BuggerImageEncoding.pickedAttachment(
                                data: itemData,
                                mimeType: contentType?.preferredMIMEType,
                                fileExtension: contentType?.preferredFilenameExtension,
                                screen: screen
                            )
                        }
                        attachments.append(attachment)
                    }
                }
                return attachments
            },
            loadFromManual: { [] }
        )
    }
}

struct BuggerScreenshotThumbnail: View {
    let data: Data
    let thumbnail: UIImage?
    let onDelete: () -> Void
    let onTap: (() -> Void)?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            thumbnailView
                .frame(width: 120, height: 180)
                .background(Color.black.opacity(0.05))
                .cornerRadius(12)
                .clipped()
                .contentShape(Rectangle())
                .onTapGesture {
                    onTap?()
                }

            Button(action: onDelete) {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.white, .black.opacity(0.6))
            }
            .padding(6)
        }
    }

    @ViewBuilder
    private var thumbnailView: some View {
        if let image = thumbnail {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else if let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            Color.gray.opacity(0.2)
                .overlay(Text("Invalid").font(.caption))
        }
    }
}

struct AddScreenshotTile: View {
    let title: String
    let isLoading: Bool

    init(title: String = "Add", isLoading: Bool = false) {
        self.title = title
        self.isLoading = isLoading
    }

    var body: some View {
        VStack(spacing: 8) {
            if isLoading {
                ProgressView()
            } else {
                Image(systemName: "plus")
                    .font(.title2)
            }
            Text(title)
                .font(.caption)
        }
        .frame(width: 120, height: 180)
        .background(Color.black.opacity(0.04))
        .cornerRadius(12)
    }
}

// UIMocks' preview fixtures only exist in Debug builds.
#if DEBUG
#Preview {
    BuggerScreenshotCarousel(
        viewModel: BuggerScreenshotCarouselViewModel(source: .previewMock)
    )
    .padding()
}
#endif
