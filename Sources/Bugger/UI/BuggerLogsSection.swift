import SwiftUI
import UIKit

/// The app's logs in the report: collected when the report opens, shown to the reporter, and
/// sent unless the reporter leaves them out.
@Observable
@MainActor
final class BuggerLogsViewModel: BuggerReportProviding, SectionTitleProviding {
    enum State {
        case loading
        case loaded(BugReportAttachment)
        /// The provider returned `nil` or blank text.
        case empty
        /// The provider threw.
        case failed
    }

    let sectionTitle = "App logs"

    private let bugger: Bugger
    /// The provider call in flight, if any. At most one runs at a time.
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    private(set) var state: State = .loading
    /// Whether the log is sent. On by default; the reporter can turn it off, also while it loads.
    var isIncluded = true

    init(bugger: Bugger) {
        self.bugger = bugger
    }

    /// Asks the log provider, unless it already answered, and waits for it.
    ///
    /// Cancelling the caller, as SwiftUI's `.task` does when the report goes away, cancels the
    /// provider call. A call that is still running isn't started again: a later caller waits for
    /// it, and asks again only if it was cancelled before it returned logs.
    func loadIfNeeded() async {
        while isLoading, !Task.isCancelled {
            let task = loadTask ?? startLoading()
            await withTaskCancellationHandler {
                await task.value
            } onCancel: {
                task.cancel()
            }
        }
    }

    private func startLoading() -> Task<Void, Never> {
        let task = Task { [weak self, bugger] in
            let result: Result<BugReportAttachment?, any Error>
            do {
                let log = try await bugger.collectLogs()
                result = .success(log)
            } catch {
                result = .failure(error)
            }
            self?.finishLoading(result, wasCancelled: Task.isCancelled)
        }
        loadTask = task
        return task
    }

    private func finishLoading(_ result: Result<BugReportAttachment?, any Error>, wasCancelled: Bool) {
        loadTask = nil
        switch result {
        case .success(let log?):
            state = .loaded(log)
        case .success(.none) where !wasCancelled:
            state = .empty
        case .failure where !wasCancelled:
            state = .failed
        default:
            // Cancelled before it had logs: stays loading, so the next `loadIfNeeded` asks again.
            break
        }
    }

    var isLoading: Bool {
        if case .loading = state { true } else { false }
    }

    /// The trimmed log, once loaded.
    var log: BugReportAttachment? {
        if case .loaded(let log) = state { log } else { nil }
    }

    /// While the logs load and are included, the report waits for them rather than leaving out
    /// logs the reporter expected, or sending logs they haven't seen.
    var isBlockingSubmit: Bool {
        isLoading && isIncluded
    }

    var text: String {
        log.map { String(decoding: $0.data, as: UTF8.self) } ?? ""
    }

    /// The log's size, such as "12 KB".
    var sizeDescription: String {
        ByteCountFormatter.string(fromByteCount: Int64(log?.data.count ?? 0), countStyle: .file)
    }

    /// What the collection came to, for the section and for VoiceOver. `nil` while loading.
    var statusMessage: String? {
        switch state {
        case .loading: nil
        case .loaded: "App logs collected, \(sizeDescription). They're sent unless you turn them off."
        case .empty: "The app has no logs to include."
        case .failed: "The app's logs couldn't be collected, so the report is sent without them."
        }
    }

    /// Adds the log only once the reporter could see it, and only while it is included.
    func apply(to draft: BuggerReportDraft) async throws -> BuggerReportDraft {
        guard isIncluded, let log else { return draft }
        var draft = draft
        draft.attachments.append(log)
        return draft
    }
}

/// The "Include app logs" switch and the button that shows the log's text, a loading row while
/// the logs are collected, or why there are none.
struct BuggerLogsRows: View {
    @Bindable var viewModel: BuggerLogsViewModel
    @State private var isShowingLog = false

    var body: some View {
        switch viewModel.state {
        case .loading, .loaded:
            Toggle(isOn: $viewModel.isIncluded) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Include app logs")
                    if viewModel.isLoading {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Collecting…")
                        }
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    } else {
                        Text(viewModel.sizeDescription)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if viewModel.log != nil {
                Button("View Logs") {
                    isShowingLog = true
                }
                .accessibilityHint("Shows the log text that is sent with the report.")
                .sheet(isPresented: $isShowingLog) {
                    BuggerLogSheet(text: viewModel.text)
                }
            }
        case .empty, .failed:
            Text(viewModel.statusMessage ?? "")
                .foregroundStyle(.secondary)
        }
    }
}

/// The log's text, read-only, in a monospaced font.
private struct BuggerLogSheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            BuggerLogTextView(text: text)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("App Logs")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            dismiss()
                        }
                    }
                }
        }
    }
}

/// A `UITextView`, because a SwiftUI `Text` lays out all of a long log at once.
private struct BuggerLogTextView: UIViewRepresentable {
    let text: String

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.backgroundColor = .systemBackground
        textView.font = UIFontMetrics(forTextStyle: .footnote)
            .scaledFont(for: .monospacedSystemFont(ofSize: 13, weight: .regular))
        textView.adjustsFontForContentSizeCategory = true
        textView.textContainerInset = .init(top: 12, left: 8, bottom: 12, right: 8)
        textView.accessibilityLabel = "App logs"
        textView.text = text
        return textView
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        if uiView.text != text {
            uiView.text = text
        }
    }
}

#if DEBUG
#Preview("App logs") {
    let bugger = Bugger(
        deviceInfoProvider: DefaultDeviceInfoProvider(),
        screenshotProvider: nil,
        logProvider: LogProvider {
            """
            10:11:38 [Network] GET /settings 200 in 120 ms
            10:11:40 [Settings] Save tapped
            10:11:41 [Database] Write lock held for 5,012 ms
            """
        },
        packer: JSONReportPacker(),
        submitter: NoopReportSubmitter()
    )
    return BuggerReporterView(bugger: bugger, screenshotSource: nil)
}
#endif
