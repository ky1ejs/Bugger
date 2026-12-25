# Bugger

Bugger lets people report bugs and send feedback from inside your iOS app. They shake the device, take a screenshot, or tap your own button. Then they describe the problem by typing or dictating, and annotate the screenshot. Bugger sends the report to your server.

- Opens by shake, screenshot or your own code, after a "Found a bug?" bar that the user can ignore.
- Captures the screen, with views you mark blacked out. The reporter can annotate or remove each screenshot before sending.
- Dictation with on-device speech recognition.
- Attaches your app's logs, if you supply them. The reporter can read them and leave them out.
- Sends reports to your server as a documented multipart request, or to any `ReportSubmitting` you write.
- Anonymous by default: reports identify the reporter or device only if you opt in.
- Every part can be turned off by the developer, including at runtime.

## Requirements

- iOS 17 or later
- Swift 6 (Xcode 16 or later)

## Installation

Add Bugger with Swift Package Manager. In Xcode, choose File > Add Package Dependencies and enter `https://github.com/ky1ejs/Bugger`. Or add it in `Package.swift`:

```swift
.package(url: "https://github.com/ky1ejs/Bugger", exact: "2.1.0")
```

Versions 0.x and 1.0.0 are an older, unrelated API.

## Quick Start

```swift
import Bugger
import SwiftUI

@main
struct MyApp: App {
    let bugger = Bugger(
        deviceInfoProvider: DefaultDeviceInfoProvider(),
        screenshotProvider: nil,
        packer: JSONReportPacker(),
        submitter: HTTPReportSubmitter(url: URL(string: "https://api.example.com/bug-reports")!)
    )

    var body: some Scene {
        WindowGroup {
            ContentView()
                .buggerReporting(bugger)
        }
    }
}
```

Shaking the device or taking a screenshot now shows the "Found a bug?" bar. The sections below cover each part.

## Opening Bugger

Apply `.buggerReporting(...)` once, near the root of each scene:

```swift
WindowGroup {
    ContentView()
        .buggerReporting(
            bugger,
            isEnabled: reportingEnabled,      // e.g. from remote config or a user setting
            triggers: [.shake, .screenshot]   // the default; [] opens it only from code
        )
}
```

When the user shakes the device or takes a screenshot, Bugger captures the screen straight away, so the image matches what they saw. Then a "Found a bug?" bar slides up from the bottom of the screen for a few seconds, or longer with VoiceOver. Tapping "Report a Bug" opens the report with that screenshot attached. Ignoring the bar, or closing it, does nothing. With `asksBeforeOpening: false`, the report opens straight away instead.

Bugger shows the bar and the report in its own window above the app. It appears over the app's sheets, and the app can keep presenting and dismissing its own UI underneath. One bar or one report shows per scene at a time.

To open it from your own UI, read the action from the environment. It is `nil` while reporting is disabled, so the button can hide itself. Opening from code never shows the bar:

```swift
@Environment(\.buggerReport) private var buggerReport

var body: some View {
    if let buggerReport {
        Button("Report a bug") { buggerReport() }
    }
}
```

All of these can change at any time:

- `isEnabled: false` turns everything off. Shakes and screenshots do nothing, `buggerReport` is `nil`, and a bar or report that is open closes without sending.
- `triggers:` picks the automatic triggers. `[]` leaves only your own button.
- `asksBeforeOpening:` shows the bar first (the default), or opens the report directly.
- `attachesScreenshot: false` opens Bugger without capturing the screen.

While the reporter has typed something or changed the screenshots, swiping the report down is blocked, and Cancel asks before discarding. Cancel is disabled while a report is being submitted.

Notes:

- SwiftUI has no shake event, so Bugger hooks `UIWindow.motionEnded(_:with:)` the first time a shake trigger is turned on. It posts its own notification and then calls the original implementation. Bugger reacts first, so if your app already uses shake for something else, such as a debug menu, turn off the `.shake` trigger. A view controller that handles the shake without calling `super` stops it before Bugger sees it.
- iOS also offers "Undo Typing" when the user shakes while editing text. Set `UIApplication.shared.applicationSupportsShakeToEdit = false` if both appearing is a problem.
- The screenshot trigger uses Bugger's own capture, not the user's screenshot, so it needs no photo library access.
- The one-at-a-time rule covers reports opened by `.buggerReporting`. A `BuggerScreen` that your app presents itself is separate.

## Screenshots

`BuggerScreenCapture` captures the app's screen as an image attachment. Capture before presenting `BuggerScreen`, so the image shows the app and not Bugger, then pass it in:

```swift
let screenshot = BuggerScreenCapture.capture()
// later, when presenting:
BuggerScreen(bugger: bugger, screenshots: [screenshot].compactMap { $0 })
```

The reporter sees the screenshot in the report and can annotate or remove it. With `allowsPhotoLibrary: true` (the default), an "Add" tile also lets them attach any image from the photo library, such as a screenshot or a photo of the problem. Bugger shrinks and encodes it the same way as a capture. The picker runs out of process, so the app needs no photo library permission or `NSPhotoLibraryUsageDescription`. With `false`, only the screenshots you pass in are shown.

`BuggerScreen` reads its arguments once, when it first appears. A parent view re-rendering doesn't reset what the reporter typed, attached or removed.

### What the capture includes

The screenshot is uploaded with the report, so check what it can contain:

- Every visible window of the scene, including alerts, sheets and overlays that the app or its SDKs present in-process. Pass `includingWindow:` to leave windows out.
- Not the keyboard, its suggestions or input accessory views: their UIKit windows are left out by default (`BuggerScreenCapture.isAppWindow`).
- Not system permission prompts or the status bar, which other processes draw.

Black out sensitive views, such as account numbers or messages, with `.buggerRedacted()` in SwiftUI or `BuggerScreenCapture.redact(view)` in UIKit.

In an app with more than one scene, pass the scene to capture, for example `BuggerScreenCapture.capture(scene: view.window?.windowScene)`. Otherwise Bugger picks the foreground scene that holds the key window.

So reports upload quickly from a phone, screenshots are kept small:

- At most 2 pixels per point. A capture on a 3x iPhone is made at 2x, which keeps text sharp at under half the pixels.
- Bugger encodes each screenshot as both PNG and JPEG (quality 0.85). It sends the PNG unless the JPEG is at least a quarter smaller, with the matching type and file extension (`screenshot.png` or `screenshot.jpg`). Screens full of photos or artwork go as JPEG, where PNG would run to several megabytes; plain UI can stay a sharp, lossless PNG.

Annotated screenshots are handled the same way. Images from the photo library are encoded the same way too, with these differences:

- A screenshot is shrunk to 2x only when it is the size of a screenshot of the device's own screen: an iPad or 2x screenshot synced from another device keeps its size.
- Any image is shrunk so its longest edge is at most 3072 pixels. A 48-megapixel camera photo goes as about 7 megapixels; no iPhone or iPad screenshot is that large.
- HEIC and other formats are sent as PNG or JPEG.
- Location, date, camera and other EXIF, IPTC and XMP metadata are removed.

Your server should accept both `image/png` and `image/jpeg`.

## Speech Input

Reporters can dictate the description instead of typing it. Pass an engine to turn it on:

```swift
BuggerScreen(speechTranscriptionEngine: OnDeviceSpeechTranscriptionEngine())
```

Without an engine, the composer has no microphone button.

`OnDeviceSpeechTranscriptionEngine` uses Apple's speech recognizer and keeps the audio on the device. If the device can't recognize the locale on-device, the composer says speech isn't available rather than sending audio to Apple. Most simulators have no on-device recognition, so try it on a real device. On iOS 26 and later, when Apple Intelligence is available, the transcription is rewritten on the device into a short "What happened / Expected" report.

Add both of these keys to the host app's Info.plist. iOS terminates the app on the first permission request if either is missing:

- `NSMicrophoneUsageDescription`
- `NSSpeechRecognitionUsageDescription`

If the reporter denies either permission, the composer explains why and links to Settings.

To use another speech service, implement `BuggerSpeechTranscriptionEngine`.

## Logs

Bugger can attach your app's logs to each report. It doesn't collect them itself: your app supplies them, as text, from wherever it keeps them.

```swift
let bugger = Bugger(
    deviceInfoProvider: DefaultDeviceInfoProvider(),
    screenshotProvider: nil,
    logProvider: LogProvider {
        try await AppLog.shared.recentLines()
    },
    packer: JSONReportPacker(),
    submitter: HTTPReportSubmitter(url: URL(string: "https://api.example.com/bug-reports")!)
)
```

Bugger asks for the logs when the report opens, off the main actor, so the reporter sees them before submitting. An "App logs" section shows "Collecting…" while the provider runs, then the logs' size, a "View Logs" button that shows the text, and an "Include app logs" switch, which is on. Turning it off sends the report without them. VoiceOver announces when the logs are ready, or that there are none.

While the logs are still being collected and the switch is on, Submit waits for them and says so, so the report never leaves out logs the reporter expected or sends logs they haven't seen. Turning the switch off submits straight away without them. If the provider returns `nil` or blank text, the section says the app has no logs to include; if it throws, it says they couldn't be collected. Either way the report is sent without logs.

Bugger asks once per report. Closing the report cancels the provider's task, so a slow provider should check for cancellation, for example with `try Task.checkCancellation()` between steps.

Bugger doesn't read or redact the logs. Leave out personal data, such as tokens, email addresses and message text, before returning them, and say in your privacy policy that reports can include logs.

Reports keep logs small: `maxLogBytes` (1 MiB, 1,048,576 bytes, by default) caps them in UTF-8 bytes. A longer log keeps its newest whole lines, after one first line that says earlier lines were left out:

```
[Earlier log lines were left out to keep the report small.]
```

Bugger replaces characters that could mislead someone who reads the log in a terminal with U+FFFD (`�`), before the reporter sees it: C0 control characters other than tab, line feed and carriage return (so NUL and the escape character too), DEL (U+007F), the C1 control characters (U+0080 to U+009F, which some terminals read as escapes: xterm.js treats U+009B as CSI and U+009D as OSC), and the bidi overrides and isolates (U+202A to U+202E and U+2066 to U+2069). The cap counts the 3 bytes each replacement takes. To send less, pass a smaller cap, for example `Bugger(..., logProvider: provider, maxLogBytes: 256 * 1024, ...)`.

If your app logs with `Logger` from `os`, it can read its own recent entries back with `OSLogStore`:

```swift
import OSLog

struct RecentOSLogProvider: LogProviding {
    func collectLogs() async throws -> String? {
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        let start = store.position(date: Date().addingTimeInterval(-15 * 60))
        return try store.getEntries(at: start)
            .compactMap { $0 as? OSLogEntryLog }
            .filter { $0.subsystem == "com.example.myapp" }
            .map { "\($0.date.formatted(.iso8601)) [\($0.category)] \($0.composedMessage)" }
            .joined(separator: "\n")
    }
}
```

The logs go in the report as one `logs.txt` attachment. See "The request".

## What a Report Contains

A report holds only what is listed here, and the reporter sees all of it before submitting except the reporter and device details.

| Field | Source | Default |
|---|---|---|
| Description | Typed or dictated by the reporter. Dictation runs on the device. | Always |
| Category | Picked by the reporter, from your `CategoriesProviding`. | If you provide categories |
| Screenshots | Captured by Bugger (see "What the capture includes") or picked from the photo library: screenshots or photos, without their location or other metadata. The reporter can annotate or remove each one. | If you capture or allow the library |
| App logs | Your `LogProviding`, trimmed to `maxLogBytes` (see "Logs"). The reporter can read them and leave them out. | If you provide logs |
| Reporter | `BugReporterProviding` | Anonymous: `id` "anonymous", `displayName` "Anonymous" |
| Device | `DeviceInfoProviding`: OS name and version, model ("iPhone"), your app's version and build | No device identifier |

The defaults identify nobody. To identify the reporter, choose one:

- For signed-in users, supply them yourself:

  ```swift
  Bugger(
      bugReporterProvider: BugReporterProvider {
          BugReporter(id: session.userID, displayName: session.name, reachoutIdentifier: session.email)
      },
      deviceInfoProvider: DefaultDeviceInfoProvider(),
      ...
  )
  ```

- To link reports from the same device without accounts, opt in to the identifier-for-vendor, a stable ID for the device across your apps: `DefaultBugReporterProvider(including: .identifierForVendor)` as the reporter ID, or `DefaultDeviceInfoProvider(includesIdentifierForVendor: true)` in the device details. `.deviceName` adds `UIDevice.name`, which is a generic name such as "iPhone" since iOS 16, unless the app has Apple's user-assigned device name entitlement.

If you identify reporters, say so in your privacy policy and App Store privacy details.

## Sending Reports to Your Server

`HTTPReportSubmitter` uploads each report as one `multipart/form-data` POST:

```swift
let bugger = Bugger(
    deviceInfoProvider: DefaultDeviceInfoProvider(),
    screenshotProvider: nil,
    packer: JSONReportPacker(),
    submitter: HTTPReportSubmitter(
        url: URL(string: "https://api.example.com/bug-reports")!,
        headers: { ["Authorization": "Bearer \(try await session.accessToken())"] }
    )
)
```

`headers` runs before every upload, so a token can be refreshed in between. If it throws, nothing is sent and the reporter sees "Submit failed".

### The request

```
POST /bug-reports
Content-Type: multipart/form-data; boundary=Bugger-<uuid>
<your headers>

--Bugger-<uuid>
Content-Disposition: form-data; name="report"; filename="report.json"
Content-Type: application/json

<report JSON, below>
--Bugger-<uuid>
Content-Disposition: form-data; name="attachment"; filename="screenshot.jpg"
Content-Type: image/jpeg

<file bytes>
--Bugger-<uuid>
Content-Disposition: form-data; name="attachment"; filename="logs.txt"
Content-Type: text/plain; charset=utf-8

<log text>
--Bugger-<uuid>--
```

There is one `attachment` part per file, possibly none. Screenshots are `image/png` or `image/jpeg`. The app's logs, if it supplies them and the reporter leaves them in, are one more part: `logs.txt`, labelled `text/plain; charset=utf-8`, UTF-8 text with the characters listed in "Logs" replaced, at most `maxLogBytes`. Find it by its filename or type, not its position: it comes after the screenshots in the report, but screenshots from a `ScreenshotProviding` come after it. Other attachments keep the `Content-Type` they were given. Servers should accept `text/plain` as well as images; a server that accepts only images rejects a report that has logs. The report JSON:

```json
{
  "id": "19DE9A9B-DB9A-4B3A-A716-AA58EB9649B9",
  "createdAt": "2026-11-19T10:11:41Z",
  "description": "Tapping Save froze the app",
  "categories": [{ "identifier": "ui", "displayName": "UI" }],
  "reporter": { "id": "...", "displayName": "...", "reachoutIdentifier": "..." },
  "deviceInfo": {
    "systemName": "iOS",
    "systemVersion": "26.1",
    "model": "iPhone",
    "localizedModel": "iPhone",
    "identifierForVendor": "...",
    "appVersion": "3.2",
    "appBuild": "412"
  },
  "attachments": [
    { "id": "AE6CAF7A-640B-47E7-894B-060D23DC4FFC", "filename": "screenshot.jpg", "mimeType": "image/jpeg" },
    { "id": "5C1F7E2A-3B9D-4C55-9E1A-2F6B8D0C4A71", "filename": "logs.txt", "mimeType": "text/plain" }
  ]
}
```

- `attachments[].filename` matches the `filename` of an `attachment` part. Filenames are unique within a report: a repeated name gets "-2", "-3" before the extension.
- `id` is a new UUID for every submit attempt, so a retry after a failed upload arrives with a new `id`. Deduplicate on content if that matters to you.
- `reachoutIdentifier`, `identifierForVendor`, `appVersion` and `appBuild` are left out when there is no value. By default there is none, and the reporter is `{"id": "anonymous", "displayName": "Anonymous"}`. See "What a Report Contains".
- Dates are ISO 8601, in UTC.

### Responses

Any 2xx response counts as success, and Bugger closes. Anything else throws `HTTPReportSubmitter.Error.unexpectedStatus(code, body:)`. The reporter sees "Submit failed" and can try again, with their report intact.

After each attempt, the submitter deletes the temporary attachment files, because a retry packs the report again.

To check that a server accepts the format, run the opt-in live test against it, for example a local one:

```sh
TEST_RUNNER_BUGGER_LIVE_SUBMIT_URL=http://127.0.0.1:8080/bug-reports \
  xcodebuild test -scheme Bugger -destination "platform=iOS Simulator,name=iPhone 17" \
  -only-testing:BuggerTests/HTTPReportSubmitterTests/testLiveServerIfConfigured
```

## Building Blocks

- `BugReport`: in-memory report draft with `description`, `reporter`, `deviceInfo`, `categories` (`BugReportCategory`), and attachments.
- `BugReporter`: reporter identity (`id`, `displayName`, optional `reachoutIdentifier`).
- `DeviceInfo`: normalized device metadata captured at submit time.
- `BugReportPackage`: packaged output ready for delivery (`payload` JSON + `attachments` persisted on disk).
- `Bugger`: orchestrator that builds a `BugReport` (`draftReport`) and then packs/submits it (`submit`).

To build your own UI, call `draftReport` and `submit` directly. `draftReport` doesn't add logs: call `collectLogs()` for the trimmed `logs.txt` attachment, show it to the reporter, and pass it in `attachments`.

Supporting extension points:

- `BugReportPacking` (default: `JSONReportPacker`)
- `ReportSubmitting` (default: `NoopReportSubmitter`, which sends nothing; `HTTPReportSubmitter` uploads to your server)
- `BugReporterProviding` (`DefaultBugReporterProvider`, `BugReporterProvider`) / `DeviceInfoProviding` (`DefaultDeviceInfoProvider`) / `ScreenshotProviding` / `CategoriesProviding` / `LogProviding` (`LogProvider`)
- `BugReportCategory`: category type with `identifier` and `displayName`.

## Demo App

The repository includes a demo app in `Demo/`.

1. Open `Demo/Demo.xcodeproj` in Xcode.
2. Select the `demo` scheme.
3. Run it on an iOS Simulator or a device.

The demo has switches for reporting and each trigger, a "Report a bug" button, and buttons that simulate a shake and a screenshot. The simulator can't always send those events. Its reports include a few sample log lines.

## License

Bugger is available under the MIT license. See [LICENSE](LICENSE).
