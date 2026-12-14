import SwiftUI
import UIKit

/// The app's logs in the report: collected when the report opens, shown to the reporter, and
/// sent unless the reporter leaves them out.
@Observable
@MainActor
final class BuggerLogsViewModel: BuggerReportProviding, SectionTitleProviding {
    let sectionTitle = "App logs"

    private let bugger: Bugger
    private var loadTask: Task<BugReportAttachment?, Never>?

    /// The trimmed log, once loaded. `nil` while loading, and when there are no logs.
    private(set) var log: BugReportAttachment?
    /// Whether the log is sent. On by default; the reporter can turn it off.
    var isIncluded = true

    init(bugger: Bugger) {
        self.bugger = bugger
    }

    /// Asks the log provider once. A provider that throws leaves the report without logs.
    func loadIfNeeded() async {
        if loadTask == nil {
            loadTask = Task { [bugger] in
                try? await bugger.collectLogs()
            }
        }
        log = await loadTask?.value
    }

    var text: String {
        log.map { String(decoding: $0.data, as: UTF8.self) } ?? ""
    }

    /// The log's size, such as "12 KB".
    var sizeDescription: String {
        ByteCountFormatter.string(fromByteCount: Int64(log?.data.count ?? 0), countStyle: .file)
    }

    /// Adds the log only once the reporter could see it, and only while it is included.
    func apply(to draft: BuggerReportDraft) async throws -> BuggerReportDraft {
        guard isIncluded, let log else { return draft }
        var draft = draft
        draft.attachments.append(log)
        return draft
    }
}

/// The "Include app logs" switch and the button that shows the log's text.
struct BuggerLogsRows: View {
    @Bindable var viewModel: BuggerLogsViewModel
    @State private var isShowingLog = false

    var body: some View {
        Toggle(isOn: $viewModel.isIncluded) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Include app logs")
                Text(viewModel.sizeDescription)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        Button("View Logs") {
            isShowingLog = true
        }
        .accessibilityHint("Shows the log text that is sent with the report.")
        .sheet(isPresented: $isShowingLog) {
            BuggerLogSheet(text: viewModel.text)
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
