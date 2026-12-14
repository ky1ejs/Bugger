//
//  ContentView.swift
//  demo
//
//  Created by Fabio Milano on 2/16/26.
//

import SwiftUI
import Bugger

struct ContentView: View {
    enum ProviderOption: String, CaseIterable, Identifiable {
        case composerOnly = "Just Composer"
        case composerAndScreenshots = "Screenshots"

        var id: String { rawValue }
        var allowsScreenshots: Bool {
            switch self {
            case .composerOnly:
                return false
            case .composerAndScreenshots:
                return true
            }
        }
    }

    @State private var providerOption: ProviderOption = .composerAndScreenshots
    @State private var activeSetup: DemoSetup?
    @State private var reportingEnabled = true
    @State private var shakeTrigger = true
    @State private var screenshotTrigger = true
    @State private var lastSubmittedReport: String?
    @State private var asksBeforeOpening = true
    // Created once: rebuilding them on every redraw would hand Bugger new instances each time.
    @State private var bugger = makeDemoBugger()
    @State private var speechEngine = OnDeviceSpeechTranscriptionEngine()

    private var triggers: BuggerTrigger {
        var triggers: BuggerTrigger = []
        if shakeTrigger { triggers.insert(.shake) }
        if screenshotTrigger { triggers.insert(.screenshot) }
        return triggers
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Submit strategy") {
                    Text("On device (No-op)")
                        .foregroundStyle(.secondary)
                        // Shows redaction: this row is blacked out in captured screenshots.
                        .buggerRedacted()
                }

                Section {
                    Toggle("Reporting enabled", isOn: $reportingEnabled)
                    Toggle("Shake to report", isOn: $shakeTrigger)
                        .disabled(!reportingEnabled)
                    Toggle("Screenshot to report", isOn: $screenshotTrigger)
                        .disabled(!reportingEnabled)
                    Toggle("Ask before opening", isOn: $asksBeforeOpening)
                        .disabled(!reportingEnabled)
                    ReportBugButton()
                    if let lastSubmittedReport {
                        Text("Last report: \(lastSubmittedReport)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Triggers")
                } footer: {
                    Text("With reporting disabled, shakes and screenshots do nothing and the button is hidden.")
                }

                Section {
                    Button("Simulate shake") { simulateShake() }
                    Button("Simulate shake in 3 seconds") {
                        Task {
                            try? await Task.sleep(for: .seconds(3))
                            simulateShake()
                        }
                    }
                    Button("Simulate screenshot") {
                        NotificationCenter.default.post(name: UIApplication.userDidTakeScreenshotNotification, object: nil)
                    }
                } header: {
                    Text("Simulator")
                } footer: {
                    Text("The simulator can't always shake or take a hardware screenshot. These send the same events through the app's key window.")
                }

                Section("Providers") {
                    Picker("Providers", selection: $providerOption) {
                        ForEach(ProviderOption.allCases) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text("Composer is always included.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Bugger Demo")
            .safeAreaInset(edge: .bottom) {
                Button {
                    // Capture before presenting, so the screenshot shows the demo and not Bugger.
                    let screenshot = providerOption.allowsScreenshots
                        ? BuggerScreenCapture.capture()
                        : nil
                    activeSetup = DemoSetup(
                        bugger: bugger,
                        allowsPhotoLibrary: providerOption.allowsScreenshots,
                        screenshots: [screenshot].compactMap { $0 },
                        speechTranscriptionEngine: speechEngine,
                        showsOnDevicePackagePreview: true
                    )
                } label: {
                    Text("Build it!")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(.ultraThinMaterial)
            }
        }
        .sheet(item: $activeSetup) { setup in
            BuggerSheet(setup: setup)
        }
        .buggerReporting(
            bugger,
            isEnabled: reportingEnabled,
            triggers: triggers,
            asksBeforeOpening: asksBeforeOpening,
            speechTranscriptionEngine: speechEngine,
            onSubmit: { package in
                lastSubmittedReport = package.reportID.uuidString
            }
        )
    }
}

/// Sends a shake through the key window, the way UIKit delivers a real one.
@MainActor
private func simulateShake() {
    let window = UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .flatMap(\.windows)
        .first(where: \.isKeyWindow)
    window?.motionEnded(.motionShake, with: nil)
}

/// Opens Bugger from app code. Hidden while reporting is disabled.
private struct ReportBugButton: View {
    @Environment(\.buggerReport) private var buggerReport

    var body: some View {
        if let buggerReport {
            Button("Report a bug") {
                buggerReport()
            }
        }
    }
}

private struct DemoSetup: Identifiable {
    let id = UUID()
    let bugger: Bugger
    let allowsPhotoLibrary: Bool
    let screenshots: [BugReportAttachment]
    let speechTranscriptionEngine: (any BuggerSpeechTranscriptionEngine)?
    let showsOnDevicePackagePreview: Bool
}

private struct BuggerSheet: View {
    let setup: DemoSetup
    @Environment(\.dismiss) private var dismiss
    @State private var presentedPackage: PresentedBugReportPackage?

    var body: some View {
        NavigationStack {
            BuggerScreen(
                bugger: setup.bugger,
                allowsPhotoLibrary: setup.allowsPhotoLibrary,
                screenshots: setup.screenshots,
                speechTranscriptionEngine: setup.speechTranscriptionEngine,
                onSubmit: { package in
                    guard setup.showsOnDevicePackagePreview else { return }
                    presentedPackage = PresentedBugReportPackage(package: package)
                }
            )
            .navigationTitle("Bugger")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
        .sheet(item: $presentedPackage) { item in
            BugReportPackageSheet(package: item.package)
        }
    }
}

private func makeDemoBugger() -> Bugger {
    Bugger(
        deviceInfoProvider: DefaultDeviceInfoProvider(),
        screenshotProvider: nil,
        categoriesProvider: DemoCategoriesProvider(),
        logProvider: LogProvider { demoLogs() },
        packer: JSONReportPacker(),
        submitter: NoopReportSubmitter()
    )
}

/// Sample log lines, standing in for an app's own log store. A real app should leave out
/// personal data before returning them. `nonisolated`, because the log provider runs off the main actor.
nonisolated private func demoLogs() -> String {
    let start = Date().addingTimeInterval(-60)
    let events = [
        "[App] Launched",
        "[Network] GET /settings 200 in 120 ms",
        "[Settings] Opened",
        "[Settings] Save tapped",
        "[Database] Write lock held for 5,012 ms",
        "[UI] Main thread blocked for 4.9 s",
    ]
    return events.enumerated().map { index, event in
        let time = start.addingTimeInterval(Double(index) * 8)
        return "\(time.formatted(.iso8601)) \(event)"
    }
    .joined(separator: "\n")
}

private struct DemoCategoriesProvider: CategoriesProviding {
    func fetchCategories() async throws -> [BugReportCategory] {
        [
            BugReportCategory(identifier: "ui", displayName: "UI"),
            BugReportCategory(identifier: "performance", displayName: "Performance"),
            BugReportCategory(identifier: "network", displayName: "Network")
        ]
    }
}

private struct PresentedBugReportPackage: Identifiable {
    let id = UUID()
    let package: BugReportPackage
}

private struct BugReportPackageSheet: View {
    let package: BugReportPackage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Summary") {
                    Text("Report ID: \(package.reportID.uuidString)")
                    Text("Attachments: \(package.attachments.count)")
                }

                Section("Saved files") {
                    if package.attachments.isEmpty {
                        Text("No attachment files were written.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(package.attachments) { attachment in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(attachment.filename)
                                    .font(.headline)
                                Text(attachment.mimeType)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(attachment.fileURL.path)
                                    .font(.caption2)
                                    .textSelection(.enabled)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                Section("Payload JSON") {
                    Text(payloadJSONString)
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
            .navigationTitle("Saved Package")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
    }

    private var payloadJSONString: String {
        String(data: package.payload, encoding: .utf8) ?? "<Invalid UTF-8 payload>"
    }
}

#Preview {
    ContentView()
}
