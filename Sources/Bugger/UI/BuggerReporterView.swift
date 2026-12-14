import SwiftUI

struct BuggerReporterView: View {
    private let makeViewModel: @MainActor () -> BuggerReporterViewModel
    /// Created once, on first appearance, so a parent re-render doesn't reset the report.
    @State private var viewModel: BuggerReporterViewModel?

    init(
        bugger: Bugger,
        screenshotSource: BuggerScreenshotSource? = .photoLibrary,
        screenshots: [BugReportAttachment] = [],
        speechTranscriptionEngine: (any BuggerSpeechTranscriptionEngine)? = nil,
        onSubmit: (@MainActor (BugReportPackage) -> Void)? = nil
    ) {
        self.makeViewModel = {
            BuggerReporterViewModel(
                bugger: bugger,
                screenshotSource: screenshotSource,
                screenshots: screenshots,
                speechTranscriptionEngine: speechTranscriptionEngine,
                onSubmit: onSubmit
            )
        }
    }

    var body: some View {
        if let viewModel {
            BuggerReporterForm(viewModel: viewModel)
        } else {
            Color.clear.onAppear {
                viewModel = makeViewModel()
            }
        }
    }
}

/// State a presenting container needs from the form: whether closing it would lose work.
@Observable
@MainActor
final class BuggerReportSession {
    var isSubmitting = false
    /// The reporter typed a description or changed the screenshots.
    var hasChanges = false
    /// Shows the "Discard this report?" confirmation.
    var confirmsDiscard = false
}

extension EnvironmentValues {
    @Entry var buggerReportSession: BuggerReportSession? = nil
}

private struct BuggerReporterForm: View {
    @Bindable
    var viewModel: BuggerReporterViewModel
    @Environment(\.buggerReportSession) private var session

    var body: some View {
        Form {
            Section(viewModel.composer.sectionTitle) {
                BuggerReporterComposer(
                    viewModel: viewModel.composer,
                    categoriesViewModel: viewModel.categories,
                    speechViewModel: viewModel.speech
                )
            }
            if let screenshots = viewModel.screenshots {
                Section(screenshots.sectionTitle) {
                    BuggerScreenshotCarousel(viewModel: screenshots)
                }
            }
            if viewModel.logs.log != nil {
                Section {
                    BuggerLogsRows(viewModel: viewModel.logs)
                } header: {
                    Text(viewModel.logs.sectionTitle)
                } footer: {
                    Text("Messages the app recorded, to help find the problem. Read them, or leave them out, before you submit.")
                }
            }
        }
        .task {
            await viewModel.loadCategoriesIfNeeded()
        }
        .task {
            await viewModel.logs.loadIfNeeded()
        }
        .onChange(of: viewModel.isSubmitting, initial: true) { _, isSubmitting in
            session?.isSubmitting = isSubmitting
        }
        .onChange(of: viewModel.hasChanges, initial: true) { _, hasChanges in
            session?.hasChanges = hasChanges
        }
        .onDisappear {
            // Closing the form while submitting stops the submit before it sends.
            viewModel.cancelSubmit()
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                Button {
                    viewModel.submit()
                } label: {
                    HStack(spacing: 8) {
                        if viewModel.isSubmitting {
                            ProgressView()
                        }
                        Text(viewModel.isSubmitting ? "Submitting..." : "Submit")
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(viewModel.isSubmitting || !viewModel.hasDescription)
                if viewModel.submitFailed {
                    Text("Submit failed. Please try again.")
                        .foregroundStyle(.red)
                        .font(.footnote)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial)
        }
    }
}

@Observable
@MainActor
final class BuggerReporterViewModel {
    enum State {
        case idle
        case submitting
        case submitDidFail
    }

    private let bugger: Bugger
    private let onSubmit: (@MainActor (BugReportPackage) -> Void)?
    private var submitTask: Task<Void, Error>? = nil
    private var state: State = .idle

    let composer = BuggerReporterComposerViewModel()
    let categories: BuggerCategorySelectionViewModel?
    let screenshots: BuggerScreenshotCarouselViewModel?
    let speech: BuggerComposerSpeechInputViewModel?
    let logs: BuggerLogsViewModel

    init(
        bugger: Bugger,
        screenshotSource: BuggerScreenshotSource? = .photoLibrary,
        screenshots: [BugReportAttachment] = [],
        speechTranscriptionEngine: (any BuggerSpeechTranscriptionEngine)? = nil,
        onSubmit: (@MainActor (BugReportPackage) -> Void)? = nil
    ) {
        self.bugger = bugger
        self.onSubmit = onSubmit
        self.categories = BuggerCategorySelectionViewModel(bugger: bugger)
        self.logs = BuggerLogsViewModel(bugger: bugger)
        if screenshotSource != nil || !screenshots.isEmpty {
            self.screenshots = BuggerScreenshotCarouselViewModel(
                source: screenshotSource ?? .attachedOnly,
                initialAttachments: screenshots
            )
        } else {
            self.screenshots = nil
        }
        if let speechTranscriptionEngine {
            self.speech = BuggerComposerSpeechInputViewModel(
                engine: speechTranscriptionEngine,
                onTranscription: { [composer] transcription in
                    composer.appendTranscription(transcription)
                }
            )
        } else {
            self.speech = nil
        }
    }

    private var providers: [any BuggerReportProviding] {
        var providers: [any BuggerReportProviding] = [composer]
        if let categories {
            providers.append(categories)
        }
        if let screenshots {
            providers.append(screenshots)
        }
        providers.append(logs)
        return providers
    }

    var isSubmitting: Bool {
        state == .submitting
    }

    var submitFailed: Bool {
        state == .submitDidFail
    }

    var hasDescription: Bool {
        !composer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// True once the reporter typed a description or changed the screenshots.
    var hasChanges: Bool {
        hasDescription || (screenshots?.hasChanges ?? false)
    }

    func cancelSubmit() {
        submitTask?.cancel()
        submitTask = nil
        if state == .submitting {
            state = .idle
        }
    }

    func submit() {
        submitTask?.cancel()

        state = .submitting
        submitTask = Task { [bugger] in
            do {
                let draft = try await buildDraft()
                let bugreport = try await bugger.draftReport(
                    description: draft.description,
                    attachments: draft.attachments,
                    categories: draft.categories
                )

                guard !Task.isCancelled else { return }
                let package = try await bugger.submit(bugreport)
                onSubmit?(package)
                state = .idle
            } catch {
                /// We could not draft a response, the user can try again
                state = .submitDidFail
            }
        }
    }

    private func buildDraft() async throws -> BuggerReportDraft {
        var draft = BuggerReportDraft()
        for provider in providers {
            draft = try await provider.apply(to: draft)
        }
        return draft
    }

    func loadCategoriesIfNeeded() async {
        await categories?.loadIfNeeded()
    }
}

struct BuggerReportDraft {
    var description: String = ""
    var attachments: [BugReportAttachment] = []
    var categories: [BugReportCategory] = []
}

protocol SectionTitleProviding {
    var sectionTitle: String { get }
}

@MainActor
protocol BuggerReportProviding {
    func apply(to bugger: BuggerReportDraft) async throws -> BuggerReportDraft
}

// UIMocks' preview fixtures only exist in Debug builds.
#if DEBUG
#Preview {
    BuggerReporterView(
        bugger: .preview,
        screenshotSource: .previewMock
    )
}
#endif
