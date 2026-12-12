import Foundation
import ReplayKit

/// Turns test runs into JSON (for Claude) and Markdown reports (for people).
@MainActor
enum ReportBuilder {
    static func json(for run: TestRun) -> [String: Any] {
        [
            "run_id": run.id.uuidString,
            "kind": run.kind,
            "url": run.url,
            "date": run.date.formatted(date: .abbreviated, time: .standard),
            "identity_note": "Built-in results come from simulated device profiles in Apple WebKit on an iPhone: not Android Chrome, not physical phones. Use identity_report for the property-by-property list.",
            "requested_by": run.requestedBy.rawValue,
            "summary": run.summary,
            "cross_device_notes": run.crossDeviceNotes,
            "results": run.results.map { r -> [String: Any] in
                [
                    "device_id": r.deviceID, "device": r.deviceName, "verdict": r.verdict.rawValue,
                    "http_status": nn(r.httpStatus), "title": nn(r.pageTitle), "final_url": nn(r.finalURL),
                    "ttfb_ms": nn(r.ttfbMs), "dom_content_loaded_ms": nn(r.domContentLoadedMs), "load_ms": nn(r.loadMs),
                    "transfer_kb": nn(r.transferKB), "resources": nn(r.resourceCount),
                    "viewport_width": nn(r.viewportWidth), "document_width": nn(r.documentWidth), "document_height": nn(r.documentHeight),
                    "viewport_meta": nn(r.hasViewportMeta), "small_tap_targets": nn(r.smallTapTargets),
                    "forms": nn(r.formCount), "unlabeled_inputs": nn(r.unlabeledInputs),
                    "links_checked": nn(r.linksChecked), "broken_links": r.brokenLinks,
                    "js_errors": Array(r.jsErrors.prefix(10)), "screenshot": nn(r.screenshotFile),
                    "screenshot_diff_vs_previous_percent": nn(r.baselineDiffPercent.map { ($0 * 10).rounded() / 10 }),
                    "issues": r.issues.map { "[\($0.severity.rawValue)] \($0.category): \($0.message)" },
                    "attempts": r.attempts, "seconds": (r.durationSeconds * 10).rounded() / 10,
                    "real_browser": r.realEngine.map { real -> Any in
                        ["engine": real.engine, "title": nn(real.title), "final_url": nn(real.finalURL),
                         "load_seconds": nn(real.loadSeconds.map { ($0 * 10).rounded() / 10 }),
                         "viewport_width": nn(real.viewportWidth), "document_width": nn(real.documentWidth),
                         "screenshot": nn(real.screenshotFile), "differences_vs_built_in": real.differences, "error": nn(real.error)] as [String: Any]
                    } ?? NSNull(),
                ]
            },
        ]
    }

    static func markdown(runs: [TestRun], app: AppState) -> String {
        var md = "# DeviceLab Test Report\n\n"
        md += "Generated \(Date().formatted(date: .long, time: .standard)).\n\n"
        md += "> All devices are **emulated** in Apple WebKit (screen size, user agent, simulated location). They are not physical phones; Android profiles do not use Chrome's Blink engine in the built-in browser. Results in a **Real browser results** table come from a genuine remote browser. Test traffic carries the user-agent tag `\(DeviceCatalog.testTrafficTag)`.\n\n"
        for run in runs {
            md += "## \(run.kind): \(run.url)\n\n"
            md += "- Date: \(run.date.formatted(date: .abbreviated, time: .standard))\n- Requested by: \(run.requestedBy.rawValue)\n- Summary: \(run.summary)\n\n"
            md += "| Device | Verdict | HTTP | Load (ms) | Width (doc/viewport) | JS errors | Broken links |\n|---|---|---|---|---|---|---|\n"
            for r in run.results {
                let width = r.documentWidth.map { "\($0)/\(r.viewportWidth ?? 0)" } ?? "–"
                md += "| \(r.deviceName) | \(r.verdict.rawValue) | \(r.httpStatus.map(String.init) ?? "–") | \(r.loadMs.map { String(Int($0)) } ?? "–") | \(width) | \(r.jsErrors.count) | \(r.brokenLinks.count) |\n"
            }
            let realResults = run.results.filter { $0.realEngine != nil }
            if !realResults.isEmpty {
                md += "\n### Real browser results\n\nThe same page in each device's genuine remote browser.\n\n| Device | Real browser | Title | Load (s) | Width (doc/viewport) | Differences from built-in |\n|---|---|---|---|---|---|\n"
                for r in realResults {
                    guard let real = r.realEngine else { continue }
                    if let error = real.error { md += "| \(r.deviceName) | \(real.engine) | did not run: \(error) | – | – | – |\n"; continue }
                    let width = real.documentWidth.map { "\($0)/\(real.viewportWidth ?? 0)" } ?? "–"
                    md += "| \(r.deviceName) | \(real.engine) | \(real.title ?? "–") | \(real.loadSeconds.map { String(format: "%.1f", $0) } ?? "–") | \(width) | \(real.differences.isEmpty ? "none" : real.differences.joined(separator: " ")) |\n"
                }
            }
            md += "\n### Differences between devices\n\n" + run.crossDeviceNotes.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
            for r in run.results where !r.issues.isEmpty || !r.jsErrors.isEmpty {
                md += "### \(r.deviceName)\n\n"
                for i in r.issues { md += "- **\(i.severity.rawValue.capitalized)** · \(i.category): \(i.message)\n" }
                for e in r.jsErrors.prefix(10) { md += "- `\(e.replacingOccurrences(of: "`", with: "'"))`\n" }
                for b in r.brokenLinks { md += "- Broken link: \(b)\n" }
                if let s = r.screenshotFile { md += "- Screenshot: \(s)\n" }
                md += "\n"
            }
        }
        md += "## Device configurations\n\n"
        for c in app.data.configs {
            md += "- **Device \(c.id)** \(c.spec.manufacturer) \(c.spec.model): \(c.spec.viewportText), \(c.osText), \(c.browser.rawValue), simulated location \(c.locationEnabled ? c.location.summary : "off"), network \(c.network.rawValue), route \(c.proxy?.displayText ?? "direct"), real browser \(c.realEngine?.displayText ?? "none")\n"
        }
        md += "\n## Device identity: what was simulated and what was not\n\n"
        md += "\(IdentityScope.explanation)\n\nNo device in this report is a physical phone unless a line says the phone reported itself. Apple WebKit is never reported as Android Chrome.\n\n"
        for c in app.data.configs {
            let plan = IdentityPlan.builtIn(c, simulationOn: c.identitySimulationOn, offReason: c.identitySimulationOn ? "" : "Device identity simulation is switched off for this device.")
            md += "### Device \(c.id) · \(plan.profileName) · built-in browser\n\n\(plan.statement)\n\n"
            func block(_ title: String, _ list: [IdentityProperty]) {
                guard !list.isEmpty else { return }
                md += "**\(title)**\n\n"
                for p in list { md += "- \(p.name): website sees \(p.websiteSees.replacingOccurrences(of: "\n", with: " "))\n" }
                md += "\n"
            }
            block("Simulated", plan.simulated)
            block("Real values of this iPhone (not simulated)", plan.real)
            block("Needs a real Android browser engine (not simulated, not faked)", plan.needsAndroid)
            if let kind = app.runtime(c.id)?.real.executionKind {
                let remote = IdentityPlan.remote(c, kind: kind)
                md += "Real browser connected for this device: \(remote.backend.title). \(remote.statement)\n\n"
            }
        }
        md += "To run a profile on a real Android engine: " + IdentityBackend.all.filter(\.genuineAndroidEngine).map { "\($0.title): \($0.activation)" }.joined(separator: " ") + "\n"
        return md
    }

    static func write(runs: [TestRun], app: AppState) throws -> URL {
        let text = markdown(runs: runs, app: app)
        let url = SecureStore.reportDirectory.appendingPathComponent("DeviceLab-Report-\(AppState.fileStamp()).md")
        try SecureStore.writeProtected(Data(text.utf8), to: url)
        app.log(.system, "Report", url.lastPathComponent)
        return url
    }
}

/// Records the app's own screen with ReplayKit. iOS asks the user for
/// permission each time; nothing outside DeviceLab is captured.
@MainActor
final class ScreenRecorder: ObservableObject {
    static let shared = ScreenRecorder()
    @Published var isRecording = false
    @Published var lastRecording: URL?
    @Published var errorText: String?

    var isAvailable: Bool { RPScreenRecorder.shared().isAvailable }

    func start(deviceID: Int, app: AppState) {
        let recorder = RPScreenRecorder.shared()
        guard recorder.isAvailable else { errorText = "Screen recording is not available right now."; return }
        recorder.isMicrophoneEnabled = false
        recorder.startRecording { [weak self] error in
            Task { @MainActor in
                if let error {
                    self?.errorText = error.localizedDescription
                    app.log(.user, "Screen recording", device: deviceID, error.localizedDescription, success: false)
                } else {
                    self?.isRecording = true
                    self?.errorText = nil
                    app.log(.user, "Screen recording", device: deviceID, "Started")
                }
            }
        }
    }

    func stop(deviceID: Int, app: AppState) {
        let url = SecureStore.recordingDirectory.appendingPathComponent("D\(deviceID)-\(AppState.fileStamp()).mp4")
        RPScreenRecorder.shared().stopRecording(withOutput: url) { [weak self] error in
            Task { @MainActor in
                self?.isRecording = false
                if let error {
                    self?.errorText = error.localizedDescription
                    app.log(.user, "Screen recording", device: deviceID, error.localizedDescription, success: false)
                } else {
                    try? (url as NSURL).setResourceValue(URLFileProtection.complete, forKey: .fileProtectionKey)
                    self?.lastRecording = url
                    app.log(.user, "Screen recording", device: deviceID, "Saved \(url.lastPathComponent)")
                }
            }
        }
    }
}
