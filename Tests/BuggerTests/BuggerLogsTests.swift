import XCTest
@testable import Bugger

final class BuggerLogTrimmingTests: XCTestCase {
    private let notice = BuggerLogTrimming.notice

    func testLogWithinTheCapIsSentAsItIs() {
        let logs = "first\nsecond\n"

        XCTAssertEqual(BuggerLogTrimming.trim(logs, maxBytes: logs.utf8.count), logs)
    }

    func testLogOverTheCapKeepsTheNewestWholeLinesAfterTheNotice() throws {
        let logs = (1...100).map { "line \($0)" }.joined(separator: "\n")
        let maxBytes = notice.utf8.count + 1 + 30

        let trimmed = try XCTUnwrap(BuggerLogTrimming.trim(logs, maxBytes: maxBytes))

        XCTAssertLessThanOrEqual(trimmed.utf8.count, maxBytes)
        var lines = trimmed.components(separatedBy: "\n")
        XCTAssertEqual(lines.removeFirst(), notice)
        // "line 98\nline 99\nline 100" is 24 bytes; one more line would need 8 more.
        XCTAssertEqual(lines, ["line 98", "line 99", "line 100"])
    }

    func testCutNeverSplitsAMultiByteCharacter() throws {
        // Each "é" is 2 bytes and each "😀" 4, so most cut points fall inside a character.
        let line = String(repeating: "\u{E9}\u{1F600}", count: 50)
        for budget in 1...40 {
            let maxBytes = notice.utf8.count + 1 + budget

            let trimmed = try XCTUnwrap(BuggerLogTrimming.trim(line, maxBytes: maxBytes), "budget \(budget)")

            XCTAssertLessThanOrEqual(trimmed.utf8.count, maxBytes, "budget \(budget)")
            let kept = String(trimmed.dropFirst(notice.count + 1))
            XCTAssertTrue(line.hasSuffix(kept), "budget \(budget)")
            XCTAssertFalse(kept.contains("\u{FFFD}"), "budget \(budget)")
        }
    }

    func testANewestLineLongerThanTheCapKeepsItsEnd() throws {
        let logs = "short\n" + String(repeating: "a", count: 200) + "END"
        let maxBytes = notice.utf8.count + 1 + 50

        let trimmed = try XCTUnwrap(BuggerLogTrimming.trim(logs, maxBytes: maxBytes))

        XCTAssertEqual(trimmed.utf8.count, maxBytes)
        XCTAssertTrue(trimmed.hasPrefix("\(notice)\n"))
        XCTAssertTrue(trimmed.hasSuffix("aEND"))
        XCTAssertFalse(trimmed.contains("short"))
    }

    func testEmptyBlankOrNULOnlyLogsAreDropped() {
        XCTAssertNil(BuggerLogTrimming.trim("", maxBytes: 100))
        XCTAssertNil(BuggerLogTrimming.trim(" \n\t\n", maxBytes: 100))
        XCTAssertNil(BuggerLogTrimming.trim("\0\0", maxBytes: 100))
    }

    func testNULCharactersAreRemoved() {
        XCTAssertEqual(BuggerLogTrimming.trim("a\0b\n", maxBytes: 100), "ab\n")
    }

    func testCapTooSmallForTheNoticeDropsTheLog() {
        XCTAssertNil(BuggerLogTrimming.trim(String(repeating: "x", count: 100), maxBytes: 10))
    }
}

final class BuggerCollectLogsTests: XCTestCase {
    func testLogsBecomeAPlainTextAttachment() async throws {
        let bugger = makeBugger(logProvider: LogProvider { "launched\nsaved" })

        let collected = try await bugger.collectLogs()
        let log = try XCTUnwrap(collected)

        XCTAssertEqual(log.filename, "logs.txt")
        XCTAssertEqual(log.mimeType, "text/plain")
        XCTAssertEqual(log.data, Data("launched\nsaved".utf8))
    }

    func testLogsAreTrimmedToMaxLogBytes() async throws {
        let logs = (1...1_000).map { "line \($0)" }.joined(separator: "\n")
        let bugger = makeBugger(logProvider: LogProvider { logs }, maxLogBytes: 200)

        let collected = try await bugger.collectLogs()
        let log = try XCTUnwrap(collected)

        XCTAssertLessThanOrEqual(log.data.count, 200)
        XCTAssertTrue(String(decoding: log.data, as: UTF8.self).hasSuffix("line 1000"))
    }

    func testNoProviderOrNoLogsGivesNil() async throws {
        let withoutProvider = try await makeBugger(logProvider: nil).collectLogs()
        let nilLogs = try await makeBugger(logProvider: LogProvider { nil }).collectLogs()
        let emptyLogs = try await makeBugger(logProvider: LogProvider { "" }).collectLogs()

        XCTAssertNil(withoutProvider)
        XCTAssertNil(nilLogs)
        XCTAssertNil(emptyLogs)
    }

    func testProviderErrorsReachTheCaller() async {
        struct Unavailable: Error {}
        let bugger = makeBugger(logProvider: LogProvider { throw Unavailable() })

        do {
            _ = try await bugger.collectLogs()
            XCTFail("Expected an error")
        } catch {
            XCTAssertTrue(error is Unavailable)
        }
    }

    func testDraftReportDoesNotAddLogsByItself() async throws {
        let bugger = makeBugger(logProvider: LogProvider { "launched" })

        let report = try await bugger.draftReport(description: "x")

        XCTAssertTrue(report.attachments.isEmpty)
    }
}

@MainActor
final class BuggerLogsViewModelTests: XCTestCase {
    func testLoadedLogIsIncludedByDefault() async throws {
        let viewModel = BuggerLogsViewModel(bugger: makeBugger(logProvider: LogProvider { "launched" }))

        await viewModel.loadIfNeeded()
        let draft = try await viewModel.apply(to: BuggerReportDraft())

        XCTAssertTrue(viewModel.isIncluded)
        XCTAssertEqual(viewModel.text, "launched")
        XCTAssertEqual(draft.attachments.map(\.filename), ["logs.txt"])
    }

    func testLeftOutLogIsNotSent() async throws {
        let viewModel = BuggerLogsViewModel(bugger: makeBugger(logProvider: LogProvider { "launched" }))
        await viewModel.loadIfNeeded()

        viewModel.isIncluded = false
        let draft = try await viewModel.apply(to: BuggerReportDraft())

        XCTAssertTrue(draft.attachments.isEmpty)
    }

    func testLogIsAddedAfterOtherAttachments() async throws {
        let screenshot = BugReportAttachment(data: Data([1]), mimeType: "image/png", filename: "screenshot.png")
        let viewModel = BuggerLogsViewModel(bugger: makeBugger(logProvider: LogProvider { "launched" }))
        await viewModel.loadIfNeeded()

        let draft = try await viewModel.apply(to: BuggerReportDraft(attachments: [screenshot]))

        XCTAssertEqual(draft.attachments.map(\.filename), ["screenshot.png", "logs.txt"])
    }

    func testProviderThatThrowsOrHasNoLogsShowsNoLog() async throws {
        struct Unavailable: Error {}
        for provider in [LogProvider { throw Unavailable() }, LogProvider { nil }, LogProvider { "  " }] {
            let viewModel = BuggerLogsViewModel(bugger: makeBugger(logProvider: provider))

            await viewModel.loadIfNeeded()
            let draft = try await viewModel.apply(to: BuggerReportDraft())

            XCTAssertNil(viewModel.log)
            XCTAssertTrue(draft.attachments.isEmpty)
        }
    }

    func testProviderIsAskedOnce() async {
        let counter = CallCount()
        let viewModel = BuggerLogsViewModel(bugger: makeBugger(logProvider: LogProvider {
            await counter.increment()
            return "launched"
        }))

        await viewModel.loadIfNeeded()
        await viewModel.loadIfNeeded()

        let calls = await counter.value
        XCTAssertEqual(calls, 1)
    }

    func testReportFormSendsTheLogItShowed() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bugger = makeBugger(
            logProvider: LogProvider { "launched" },
            packer: JSONReportPacker(destinationDirectory: directory)
        )
        var submitted: BugReportPackage?
        let form = BuggerReporterViewModel(bugger: bugger, screenshotSource: nil, onSubmit: { submitted = $0 })
        await form.logs.loadIfNeeded()
        form.composer.text = "It froze"

        form.submit()
        while form.isSubmitting {
            await Task.yield()
        }

        let package = try XCTUnwrap(submitted)
        XCTAssertEqual(package.attachments.map(\.filename), ["logs.txt"])
        XCTAssertEqual(package.attachments.map(\.mimeType), ["text/plain"])
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: package.payload) as? [String: Any])
        let references = try XCTUnwrap(payload["attachments"] as? [[String: Any]])
        XCTAssertEqual(references.map { $0["filename"] as? String }, ["logs.txt"])
        XCTAssertEqual(references.map { $0["mimeType"] as? String }, ["text/plain"])
        let file = try XCTUnwrap(package.attachments.first?.fileURL)
        XCTAssertEqual(try Data(contentsOf: file), Data("launched".utf8))
    }
}

private func makeBugger(
    logProvider: (any LogProviding)?,
    maxLogBytes: Int = 1_048_576,
    packer: any BugReportPacking = JSONReportPacker()
) -> Bugger {
    Bugger(
        deviceInfoProvider: StubDeviceInfo(),
        screenshotProvider: nil,
        logProvider: logProvider,
        maxLogBytes: maxLogBytes,
        packer: packer,
        submitter: NoopReportSubmitter()
    )
}

private struct StubDeviceInfo: DeviceInfoProviding {
    @MainActor func collect() -> DeviceInfo {
        DeviceInfo(systemName: "TestOS", systemVersion: "1", model: "Test", localizedModel: "Test", identifierForVendor: nil)
    }
}

private actor CallCount {
    private(set) var value = 0

    func increment() {
        value += 1
    }
}
