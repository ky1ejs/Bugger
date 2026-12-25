import Foundation

/// Orchestrator for gathering information from all relevant providers
/// and finally submit the information
public final class Bugger: Sendable {
    private let bugReporterProvider: BugReporterProviding
    private let deviceInfoProvider: DeviceInfoProviding
    private let screenshotProvider: ScreenshotProviding?
    private let categoriesProvider: CategoriesProviding?
    private let logProvider: LogProviding?
    private let maxLogBytes: Int
    private let packer: BugReportPacking
    private let submitter: ReportSubmitting
    
    public static var onDevice: Self {
        return Self(
            bugReporterProvider: DefaultBugReporterProvider(),
            deviceInfoProvider: DefaultDeviceInfoProvider(),
            screenshotProvider: nil,
            categoriesProvider: nil,
            packer: JSONReportPacker(),
            submitter: NoopReportSubmitter()
        )
    }
    
    /// - Parameters:
    ///   - logProvider: Supplies the app's logs. Bugger's report shows them, and the reporter can
    ///     read them and leave them out. `nil`, the default, sends no logs.
    ///   - maxLogBytes: The most UTF-8 bytes of logs a report carries, 1 MiB by default. Longer
    ///     logs keep their newest whole lines.
    public init(
        bugReporterProvider: BugReporterProviding = DefaultBugReporterProvider(),
        deviceInfoProvider: DeviceInfoProviding,
        screenshotProvider: ScreenshotProviding?,
        categoriesProvider: CategoriesProviding? = nil,
        logProvider: LogProviding? = nil,
        maxLogBytes: Int = 1_048_576,
        packer: BugReportPacking,
        submitter: ReportSubmitting
    ) {
        self.bugReporterProvider = bugReporterProvider
        self.deviceInfoProvider = deviceInfoProvider
        self.screenshotProvider = screenshotProvider
        self.categoriesProvider = categoriesProvider
        self.logProvider = logProvider
        self.maxLogBytes = maxLogBytes
        self.packer = packer
        self.submitter = submitter
    }

    public func draftReport(
        description: String,
        attachments: [BugReportAttachment] = [],
        categories: [BugReportCategory]? = nil
    ) async throws -> BugReport {
        let reporter = await bugReporterProvider.collect()
        let deviceInfo = await deviceInfoProvider.collect()
        let capturedAttachments: [BugReportAttachment]
        let selectedCategories: [BugReportCategory]

        if let screenshotProvider {
            capturedAttachments = try await screenshotProvider.capture()
        } else {
            capturedAttachments = []
        }

        if let categories {
            selectedCategories = categories
        } else if let categoriesProvider {
            selectedCategories = try await categoriesProvider.fetchCategories()
        } else {
            selectedCategories = []
        }

        let allAttachments = attachments + capturedAttachments
        return BugReport(
            description: description,
            reporter: reporter,
            deviceInfo: deviceInfo,
            attachments: allAttachments,
            categories: selectedCategories
        )
    }

    /// Whether a log provider was passed in, so the report has an "App logs" section.
    var hasLogProvider: Bool {
        logProvider != nil
    }

    /// The app's logs from the log provider, as a `logs.txt` attachment (`text/plain`, UTF-8),
    /// trimmed to `maxLogBytes`, with control and bidi characters replaced by U+FFFD (see
    /// `BuggerLogTrimming`). `nil` without a log provider, or when it has no logs.
    ///
    /// `BuggerScreen` calls it when it opens and shows the result to the reporter. `draftReport`
    /// doesn't add logs by itself: a custom UI should show them before passing them in `attachments`.
    public func collectLogs() async throws -> BugReportAttachment? {
        guard
            let logProvider,
            let logs = try await logProvider.collectLogs(),
            let trimmed = BuggerLogTrimming.trim(logs, maxBytes: maxLogBytes)
        else { return nil }
        var attachment = BugReportAttachment(data: Data(trimmed.utf8), mimeType: "text/plain", filename: "logs.txt")
        // Only Bugger's own log says its charset, so the app's own attachments are sent as before.
        attachment.partContentType = "text/plain; charset=utf-8"
        return attachment
    }

    public func availableCategories() async throws -> [BugReportCategory] {
        guard let categoriesProvider else {
            return []
        }
        return try await categoriesProvider.fetchCategories()
    }

    @discardableResult
    public func submit(_ report: BugReport) async throws -> BugReportPackage {
        let package = try await packer.pack(report)
        try await submitter.submit(package)
        return package
    }
}
