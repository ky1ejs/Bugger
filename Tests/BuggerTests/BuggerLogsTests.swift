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
        for budget in 4...40 {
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

    func testEmptyOrBlankLogsAreDropped() {
        XCTAssertNil(BuggerLogTrimming.trim("", maxBytes: 100))
        XCTAssertNil(BuggerLogTrimming.trim(" \n\t\n", maxBytes: 100))
    }

    func testUnsafeCharactersAreReplaced() {
        // NUL, other C0 controls, DEL, C1 controls and the bidi overrides and isolates; tab, LF and CR stay.
        let unsafe = "\0\u{1}\u{8}\u{B}\u{C}\u{E}\u{1B}\u{1F}\u{7F}\u{80}\u{85}\u{9B}\u{9D}\u{9F}\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}"
        let logs = "a\(unsafe)b\tc\r\nd"

        let trimmed = BuggerLogTrimming.trim(logs, maxBytes: 1_000)

        XCTAssertEqual(trimmed, "a" + String(repeating: "\u{FFFD}", count: unsafe.unicodeScalars.count) + "b\tc\r\nd")
        XCTAssertEqual(BuggerLogTrimming.trim("\0\0", maxBytes: 100), "\u{FFFD}\u{FFFD}")
        // Characters next to the unsafe ranges are kept.
        XCTAssertEqual(BuggerLogTrimming.trim("\u{7E}\u{A0}\u{2029}\u{202F}\u{2065}\u{206A}", maxBytes: 100), "\u{7E}\u{A0}\u{2029}\u{202F}\u{2065}\u{206A}")
    }

    func testTheCapCountsReplacedCharactersAsSent() throws {
        // Each ESC is 1 byte but is sent as U+FFFD, 3 bytes, so a log that fits before replacement doesn't after it.
        let logs = (1...50).map { "\u{1B}[31mline \($0)" }.joined(separator: "\n")
        let maxBytes = logs.utf8.count

        let trimmed = try XCTUnwrap(BuggerLogTrimming.trim(logs, maxBytes: maxBytes))

        XCTAssertLessThanOrEqual(trimmed.utf8.count, maxBytes)
        XCTAssertTrue(trimmed.hasPrefix("\(notice)\n"))
        XCTAssertTrue(trimmed.hasSuffix("\u{FFFD}[31mline 50"))
        XCTAssertFalse(trimmed.contains("\u{1B}"))
    }

    func testTheCapCountsReplacedC1ControlsAsSent() throws {
        // U+009B (CSI) is 2 bytes but is sent as U+FFFD, 3 bytes.
        let logs = (1...50).map { "\u{9B}31mline \($0)\u{85}" }.joined(separator: "\n")
        let maxBytes = logs.utf8.count

        let trimmed = try XCTUnwrap(BuggerLogTrimming.trim(logs, maxBytes: maxBytes))

        XCTAssertLessThanOrEqual(trimmed.utf8.count, maxBytes)
        XCTAssertTrue(trimmed.hasPrefix("\(notice)\n"))
        XCTAssertTrue(trimmed.hasSuffix("\u{FFFD}31mline 50\u{FFFD}"))
        XCTAssertFalse(trimmed.unicodeScalars.contains { (0x80...0x9F).contains($0.value) })
    }

    func testCapTooSmallForTheNoticeDropsTheLog() {
        XCTAssertNil(BuggerLogTrimming.trim(String(repeating: "x", count: 100), maxBytes: 10))
    }

    func testCapTooSmallForTheNewestCharacterDropsTheLog() {
        // Room for the notice and 3 bytes, but the newest character is 4: the notice alone isn't sent.
        let logs = String(repeating: "x", count: 100) + "\u{1F600}"
        for budget in 0...3 {
            XCTAssertNil(BuggerLogTrimming.trim(logs, maxBytes: notice.utf8.count + 1 + budget), "budget \(budget)")
        }
    }

    func testCutThatKeepsOnlyBlankTextDropsTheLog() {
        let logs = String(repeating: "x", count: 100) + "\n   "

        XCTAssertNil(BuggerLogTrimming.trim(logs, maxBytes: notice.utf8.count + 1 + 3))
    }

    func testLargeLogKeepsTheNewestLinesWithinTheCap() throws {
        let line = "2026-12-14T10:11:41Z [Network] GET /settings 200 in 120 ms"
        let logs = String(repeating: line + "\n", count: 300_000) + "newest"
        let maxBytes = 1_048_576
        XCTAssertGreaterThan(logs.utf8.count, 16 * maxBytes)

        let trimmed = try XCTUnwrap(BuggerLogTrimming.trim(logs, maxBytes: maxBytes))

        XCTAssertLessThanOrEqual(trimmed.utf8.count, maxBytes)
        XCTAssertGreaterThan(trimmed.utf8.count, maxBytes - line.utf8.count - 1)
        var lines = trimmed.components(separatedBy: "\n")
        XCTAssertEqual(lines.removeFirst(), notice)
        XCTAssertEqual(lines.removeLast(), "newest")
        XCTAssertTrue(lines.allSatisfy { $0 == line })
    }
}

final class BuggerCollectLogsTests: XCTestCase {
    func testLogsBecomeAPlainTextAttachment() async throws {
        let bugger = makeBugger(logProvider: LogProvider { "launched\nsaved" })

        let collected = try await bugger.collectLogs()
        let log = try XCTUnwrap(collected)

        XCTAssertEqual(log.filename, "logs.txt")
        XCTAssertEqual(log.mimeType, "text/plain")
        XCTAssertEqual(log.partContentType, "text/plain; charset=utf-8")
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
        let cases = [
            (LogProvider { throw Unavailable() }, "The app's logs couldn't be collected, so the report is sent without them."),
            (LogProvider { nil }, "The app has no logs to include."),
            (LogProvider { "  " }, "The app has no logs to include."),
        ]
        for (provider, message) in cases {
            let viewModel = BuggerLogsViewModel(bugger: makeBugger(logProvider: provider))

            await viewModel.loadIfNeeded()
            let draft = try await viewModel.apply(to: BuggerReportDraft())

            XCTAssertNil(viewModel.log)
            XCTAssertFalse(viewModel.isLoading)
            XCTAssertFalse(viewModel.isBlockingSubmit)
            XCTAssertEqual(viewModel.statusMessage, message)
            XCTAssertTrue(draft.attachments.isEmpty)
        }
    }

    func testSubmitWaitsWhileIncludedLogsLoad() async throws {
        let (gate, open) = AsyncStream<Void>.makeStream()
        let form = BuggerReporterViewModel(
            bugger: makeBugger(logProvider: LogProvider {
                for await _ in gate {}
                return "launched"
            }),
            screenshotSource: nil
        )
        let logs = try XCTUnwrap(form.logs)
        let load = Task { await logs.loadIfNeeded() }
        await Task.yield()

        XCTAssertTrue(logs.isLoading)
        XCTAssertNil(logs.statusMessage)
        XCTAssertTrue(form.isWaitingForLogs)
        logs.isIncluded = false
        XCTAssertFalse(form.isWaitingForLogs, "Leaving the logs out lets the reporter submit straight away")
        logs.isIncluded = true

        open.finish()
        await load.value

        XCTAssertFalse(form.isWaitingForLogs)
        XCTAssertEqual(logs.text, "launched")
        XCTAssertEqual(logs.statusMessage, "App logs collected, \(logs.sizeDescription). They're sent unless you turn them off.")
    }

    func testNoLogsSectionWithoutAProvider() {
        let form = BuggerReporterViewModel(bugger: makeBugger(logProvider: nil), screenshotSource: nil)

        XCTAssertNil(form.logs)
        XCTAssertFalse(form.isWaitingForLogs)
    }

    func testCancellingTheLoadCancelsTheProviderAndALaterLoadAsksAgain() async throws {
        let counter = CallCount()
        let viewModel = BuggerLogsViewModel(bugger: makeBugger(logProvider: LogProvider {
            if await counter.next() == 1 {
                // Throws as soon as the load is cancelled; otherwise the test waits and fails.
                try await Task.sleep(for: .seconds(60))
                return "too late"
            }
            return "launched"
        }))

        let first = Task { await viewModel.loadIfNeeded() }
        while await counter.value == 0 {
            try await Task.sleep(for: .milliseconds(5))
        }
        first.cancel()
        await first.value

        XCTAssertTrue(viewModel.isLoading, "A cancelled load doesn't say there are no logs")

        await viewModel.loadIfNeeded()

        let calls = await counter.value
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(viewModel.text, "launched")
    }

    func testNoSecondProviderCallWhileOneIsRunning() async throws {
        let counter = CallCount()
        let (gate, open) = AsyncStream<Void>.makeStream()
        let viewModel = BuggerLogsViewModel(bugger: makeBugger(logProvider: LogProvider {
            _ = await counter.next()
            // A provider that ignores cancellation: the wait runs in a task of its own.
            await Task { for await _ in gate {} }.value
            return "launched"
        }))

        let first = Task { await viewModel.loadIfNeeded() }
        while await counter.value == 0 {
            try await Task.sleep(for: .milliseconds(5))
        }
        first.cancel()
        let second = Task { await viewModel.loadIfNeeded() }
        try await Task.sleep(for: .milliseconds(50))

        let callsWhileRunning = await counter.value
        XCTAssertEqual(callsWhileRunning, 1)

        open.finish()
        await first.value
        await second.value

        let calls = await counter.value
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(viewModel.text, "launched", "Logs a cancelled call still returned are kept")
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
        await form.logs?.loadIfNeeded()
        form.composer.text = "It froze"

        form.submit()
        while form.isSubmitting {
            await Task.yield()
        }

        let package = try XCTUnwrap(submitted)
        XCTAssertEqual(package.attachments.map(\.filename), ["logs.txt"])
        XCTAssertEqual(package.attachments.map(\.mimeType), ["text/plain"])
        XCTAssertEqual(package.attachments.map(\.partContentType), ["text/plain; charset=utf-8"])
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

    /// Counts a call and returns its number, from 1.
    func next() -> Int {
        value += 1
        return value
    }
}
