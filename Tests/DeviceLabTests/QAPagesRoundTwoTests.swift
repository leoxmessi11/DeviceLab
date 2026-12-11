import XCTest
import WebKit
import UIKit
@testable import DeviceLab

/// Second round of page checks: dates in the simulated time zone, page dialogs, pop-up windows,
/// downloads, the guard that keeps Claude on authorized domains, and data housekeeping.
extension DeviceLabQATests {

    private func pageText(_ tab: BrowserTab, _ elementID: String) async -> String {
        (try? await tab.runJS("var e = document.getElementById('\(elementID)'); return e ? e.textContent : '';", timeout: 6)) ?? ""
    }

    private func fileExists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    // MARK: 16. Dates follow the device's simulated time zone

    func test16_DatesFollowTheDeviceTimeZone() async throws {
        let app = Env.app!
        for id in 1...5 { try? await app.startSession(id, actor: .user) }
        var zones: [String] = []
        for id in [1, 2, 5] {
            let runtime = try app.requireRuntime(id)
            let zoneID = runtime.config.location.timeZoneID
            zones.append(zoneID)
            try await Env.load(id, "/dates")
            let tab = try await Env.tab(id)
            _ = await Env.wait(8) { await self.pageText(tab, "out").hasPrefix("{") }
            let text = await pageText(tab, "out")
            let r = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
            func ints(_ key: String) -> [Int] { (r[key] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.intValue } }
            func flag(_ key: String) -> Bool { r[key] as? Bool == true }
            func whole(_ key: String) -> Int64? { (r[key] as? NSNumber)?.int64Value }
            let area = "Dates D\(id)"

            // What the offset must be at noon on 15 January 2026 in the device's zone.
            let zone = TimeZone(identifier: zoneID) ?? TimeZone.current
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            var parts = DateComponents()
            parts.year = 2026; parts.month = 1; parts.day = 15; parts.hour = 12
            let noon = calendar.date(from: parts) ?? Date()
            let expectedOffset = Int64(-zone.secondsFromGMT(for: noon) / 60)

            QA.expect(area, "Time zone and clock offset are the device's simulated zone",
                      r["zone"] as? String == zoneID && whole("offset") == expectedOffset,
                      "zone \(r["zone"] ?? "?") (configured \(zoneID)); offset \(r["offset"] ?? "?") min (expected \(expectedOffset))")
            QA.expect(area, "A date built from year, month and day is local midnight in that zone",
                      ints("ctorParts") == [2026, 0, 15, 0, 0] && flag("roundTrip"), "\(ints("ctorParts")); round trip \(flag("roundTrip"))")
            QA.expect(area, "A date text without a zone is read as local time",
                      ints("localString") == [15, 10] && flag("parseLocal"), "\(ints("localString")); Date.parse agrees: \(flag("parseLocal"))")
            QA.expect(area, "A date text with a zone, and plain numbers, stay the same moment",
                      r["utcStringISO"] as? String == "2026-01-15T10:00:00.000Z" && whole("parseUTC") == 1_768_471_200_000 && whole("utc") == 1_768_471_200_000
                        && r["fromNumber"] as? String == "2026-01-15T10:00:00.000Z",
                      "\(r["utcStringISO"] ?? "?"), parse \(r["parseUTC"] ?? "?"), UTC \(r["utc"] ?? "?"), from number \(r["fromNumber"] ?? "?")")
            QA.expect(area, "Setting the time to midnight, counting days and changing the month work",
                      ints("midnight") == [2026, 5, 20, 0, 0, 0] && whole("loopDays") == 6 && ints("setMonth") == [2, 3],
                      "midnight \(ints("midnight")); days counted \(r["loopDays"] ?? "?"); month change \(ints("setMonth"))")
            QA.expect(area, "Date still behaves like the browser's own Date for page scripts",
                      flag("nowDelta") && flag("instance") && flag("copy") && r["typeofCall"] as? String == "string" && r["json"] as? String == "{\"d\":\"2026-01-15T10:00:00.000Z\"}",
                      "typeof Date() = \(r["typeofCall"] ?? "?"); JSON \(r["json"] ?? "?")")
        }
        QA.expect("Dates", "The devices checked use different time zones", Set(zones).count >= 2, zones.joined(separator: ", "))
    }

    // MARK: 17. Page dialogs, busy pages, pop-up windows and downloads

    func test17_DialogsPopupsAndDownloads() async throws {
        let app = Env.app!
        let id = 3
        try? await app.startSession(id, actor: .user)
        let runtime = try app.requireRuntime(id)
        // No device screen is open: this is how a test or Claude drives a device in the background.
        app.devicePath = []
        app.selectedTab = .dashboard
        _ = await Env.wait(4) { !runtime.screenVisible }

        // An alert while the page loads must not hang the load.
        let alertStart = Date()
        var alertError = ""
        do { try await Env.load(id, "/alert-onload") } catch { alertError = error.localizedDescription }
        let alertSeconds = Date().timeIntervalSince(alertStart)
        var tab = try await Env.tab(id)
        let afterAlert = await Env.wait(8) { await self.pageText(tab, "state") == "after-alert" }
        QA.expect("Dialogs", "A page alert with nobody watching is closed automatically and the page carries on",
                  !runtime.screenVisible && alertError.isEmpty && afterAlert && alertSeconds < 15 && runtime.pendingDialog == nil,
                  String(format: "load took %.1f s; page went on after the alert: %@ %@", alertSeconds, afterAlert ? "yes" : "no", alertError))
        QA.expect("Dialogs", "The automatic answer is written into the device's activity list",
                  runtime.activity.contains { $0.text.contains("closed automatically") }, runtime.activity.first?.text ?? "empty")

        // A question with nobody watching is answered "Cancel".
        try await Env.load(id, "/confirm-late")
        tab = try await Env.tab(id)
        let cancelled = await Env.wait(12) { await self.pageText(tab, "answer") == "answer:false" }
        let cancelledText = await pageText(tab, "answer")
        QA.expect("Dialogs", "A page question with nobody watching is answered 'Cancel' automatically", cancelled, cancelledText)

        // A question that is answered with OK.
        try await Env.load(id, "/confirm-late")
        tab = try await Env.tab(id)
        let asked = await Env.wait(3) { runtime.pendingDialog?.isConfirm == true }
        let question = runtime.pendingDialog?.message ?? ""
        runtime.dismissDialog(accept: true)
        let accepted = await Env.wait(8) { await self.pageText(tab, "answer") == "answer:true" }
        QA.expect("Dialogs", "A page question answered with OK gives the page 'true'", asked && question == "Proceed?" && accepted, "question shown: '\(question)'; page got true: \(accepted)")

        // Stopping a session while a question is open must not crash or leave the question behind.
        try await Env.load(id, "/confirm-late")
        let openBeforeStop = await Env.wait(3) { runtime.pendingDialog != nil }
        try app.stopSession(id, actor: .user)
        QA.expect("Dialogs", "Stopping a session with an open page question closes it cleanly",
                  openBeforeStop && runtime.pendingDialog == nil && !runtime.isActive, "question open before stop: \(openBeforeStop)")
        try await app.startSession(id, actor: .user)

        // A page that is busy gives an error after the time limit instead of hanging the app.
        try await Env.load(id, "/busy?ms=5000")
        tab = try await Env.tab(id)
        try await Task.sleep(nanoseconds: 800_000_000)
        let busyStart = Date()
        var busyMessage = ""
        do { _ = try await tab.runJS("return document.getElementById('state').textContent", timeout: 2) } catch { busyMessage = error.localizedDescription }
        let busyWaited = Date().timeIntervalSince(busyStart)
        QA.expect("Dialogs", "A busy page gives an error after the time limit instead of hanging",
                  busyMessage.contains("did not answer") && busyWaited < 4, String(format: "%.1f s: %@", busyWaited, busyMessage))
        let recovered = await Env.wait(15) { await self.pageText(tab, "state") == "done" }
        QA.expect("Dialogs", "The page can be used again once it has finished", recovered, "page state 'done' read: \(recovered)")

        // window.open(): a real window in a new tab that can talk to the page that opened it.
        try await Env.load(id, "/popup-opener")
        let opener = try await Env.tab(id)
        let tabsBefore = runtime.tabs.count
        _ = try await opener.runJS("document.getElementById('open').click(); return 'ok'")
        let childOpened = await Env.wait(8) {
            guard runtime.tabs.count == tabsBefore + 1, let last = runtime.tabs.last else { return false }
            return last.urlText.contains("/popup-child") && !last.isLoading
        }
        let returned = await pageText(opener, "opened")
        QA.expect("Pop-ups", "window.open() gives the page a real window in a new tab", childOpened && returned == "window-returned",
                  "tabs \(tabsBefore) → \(runtime.tabs.count); the opening page got '\(returned)'")
        var childSees = ""
        if childOpened, let child = runtime.tabs.last { childSees = await pageText(child, "opener") }
        let messaged = await Env.wait(6) { await self.pageText(opener, "msg") == "message:hello from child" }
        QA.expect("Pop-ups", "The new window can talk to the page that opened it (window.opener)", childSees == "has-opener" && messaged,
                  "new window sees '\(childSees)'; its message arrived: \(messaged)")
        if childOpened, let child = runtime.tabs.last, child.id != opener.id { runtime.closeTab(child.id) }
        let openerTitle = (try? await opener.runJS("return document.title", timeout: 6)) ?? ""
        QA.expect("Pop-ups", "Closing the pop-up leaves the opening tab working", runtime.tabs.count == tabsBefore && openerTitle == "Popup opener", "\(runtime.tabs.count) tab(s); title '\(openerTitle)'")

        // A pop-up tab must keep reporting script errors when the tab that opened it is closed first.
        try await Env.load(id, "/popup-opener")
        let secondOpener = try await Env.tab(id)
        let tabsBeforeSecond = runtime.tabs.count
        _ = try await secondOpener.runJS("document.getElementById('open').click(); return 'ok'")
        let secondOpened = await Env.wait(8) {
            guard runtime.tabs.count == tabsBeforeSecond + 1, let last = runtime.tabs.last else { return false }
            return last.id != secondOpener.id && last.urlText.contains("/popup-child") && !last.isLoading
        }
        var orphanReported = false
        var orphanLines = 0
        if secondOpened, let orphan = runtime.tabs.last {
            runtime.closeTab(secondOpener.id)
            _ = try? await orphan.runJS("console.error('qa-orphan-popup-error'); return 'ok'", timeout: 6)
            orphanReported = await Env.wait(5) { orphan.jsErrors.contains { $0.contains("qa-orphan-popup-error") } }
            orphanLines = orphan.jsErrors.count
            runtime.closeTab(orphan.id)
        }
        QA.expect("Pop-ups", "A pop-up tab still reports script errors after the tab that opened it is closed", secondOpened && orphanReported,
                  "pop-up opened: \(secondOpened); error lines seen in it: \(orphanLines)")

        // A link marked "download" is saved, not shown; so is a file made inside the page.
        try await Env.load(id, "/download-attr")
        tab = try await Env.tab(id)
        let before = runtime.downloads.count
        _ = try await tab.runJS("document.getElementById('dl').click(); return 'ok'")
        let got = await Env.wait(10) { runtime.downloads.count > before }
        let saved = got ? runtime.downloads.first : nil
        let content = saved.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        QA.expect("Downloads", "A link marked 'download' saves the file under the name the page gave",
                  got && content.contains("alpha,1") && (saved?.lastPathComponent.hasSuffix("export.csv") ?? false), saved?.lastPathComponent ?? "no file")
        let stillThere = (try? await tab.runJS("return document.title", timeout: 6)) ?? ""
        QA.expect("Downloads", "The page stays open after the download", stillThere == "Download links", "title '\(stillThere)'")
        let beforeBlob = runtime.downloads.count
        _ = try await tab.runJS("document.getElementById('dlblob').click(); return 'ok'")
        let gotBlob = await Env.wait(10) { runtime.downloads.count > beforeBlob }
        let blobFile = gotBlob ? runtime.downloads.first : nil
        let blobContent = blobFile.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        QA.expect("Downloads", "A file made inside the page can be saved",
                  gotBlob && blobContent.contains("made,in,page") && (blobFile?.lastPathComponent.hasSuffix("made-in-page.csv") ?? false),
                  "\(blobFile?.lastPathComponent ?? "no file"); activity: \(runtime.activity.prefix(3).map(\.text).joined(separator: " | "))")
    }

    // MARK: 18. Guard for Claude, Back button, domains, saved data and housekeeping

    func test18_GuardsAndHousekeeping() async throws {
        let app = Env.app!
        let tools = app.claude.tools
        for id in 1...5 { try? await app.startSession(id, actor: .user) }
        app.devicePath = []

        // A redirect cannot carry Claude off the authorized domains.
        let four = try app.requireRuntime(4)
        // The site the tab is on (the blocked name also appears inside the test page's own address, so the host is compared).
        func onBlockedSite() -> Bool? {
            guard let text = four.activeTab?.urlText else { return nil }
            return URL(string: text)?.host == "not-authorized.invalid"
        }
        var r = await tools.execute(name: "navigate", input: ["device_ids": [4], "url": Fixture.base + "/redirect?to=http://not-authorized.invalid:8765/page2"])
        QA.expect("Guard", "A server redirect cannot carry Claude off the authorized domains",
                  !r.success && r.summary.contains("not on your authorized-domains list") && onBlockedSite() == false, r.summary)
        r = await tools.execute(name: "navigate", input: ["device_ids": [4], "url": Fixture.base + "/js-redirect?to=http://not-authorized.invalid:8765/page2"])
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let stayed = onBlockedSite() == false
        let noted = !r.success || (four.activeTab?.lastError ?? "").hasPrefix("Stopped:")
        QA.expect("Guard", "A page script cannot send Claude's tab to an unauthorized site either", stayed && noted,
                  "\(r.summary); tab at \(four.activeTab?.urlText ?? "?"); note: \(four.activeTab?.lastError ?? "none")")
        // The same kind of redirect inside the authorized domains still works for Claude.
        r = await tools.execute(name: "navigate", input: ["device_ids": [4], "url": Fixture.base + "/redirect?to=/page3?d=guard-ok"])
        QA.expect("Guard", "Redirects inside the authorized domains still work for Claude", r.success && (four.activeTab?.urlText.contains("/page3") ?? false), r.summary)

        // Back skips a page that only sends the visitor on.
        try await Env.load(1, "/links")
        let one = try await Env.tab(1)
        one.open(Fixture.url("/js-redirect?to=/page3"))
        let arrived = await Env.wait(10) { one.urlText.contains("/page3") && !one.isLoading }
        one.goBack()
        let backOnLinks = await Env.wait(8) { one.urlText.contains("/links") && !one.isLoading }
        try await Task.sleep(nanoseconds: 1_500_000_000)
        QA.expect("Navigation", "Back skips a page that only redirects", arrived && backOnLinks && one.urlText.contains("/links"), "arrived on page3: \(arrived); after Back: \(one.urlText)")

        // An address with a port or a path is stored as its plain domain.
        let added = app.addAuthorizedDomain("http://shop.example.test:8443/cart")
        QA.expect("Domains", "A domain typed with a port and a path is stored as the plain domain",
                  added && app.data.authorizedDomains.contains("shop.example.test") && app.isAuthorized(URL(string: "https://shop.example.test:8443/x")!)
                    && app.isAuthorized(URL(string: "https://m.shop.example.test/")!) && !app.isAuthorized(URL(string: "https://evilshop.example.test.attacker.invalid/")!)
                    && !app.isAuthorized(URL(string: "https://notshop.example.test/")!),
                  app.data.authorizedDomains.joined(separator: ", "))
        app.removeAuthorizedDomain("shop.example.test")

        // Logins inside web addresses stay out of logs.
        let stripped = "https://user:secret@example.com:8443/path?x=1".withoutLogin
        QA.expect("Privacy", "A login inside a web address is removed before the address is logged",
                  stripped == "https://example.com:8443/path?x=1" && "https://example.com/a@b".withoutLogin == "https://example.com/a@b", stripped)
        _ = try? await app.navigate(1, to: URL(string: "http://qauser:qapass@127.0.0.1:8765/page2?d=login")!, actor: .user, wait: true)
        let leaked = app.data.audit.contains { $0.detail.contains("qapass") } || app.runtime(1)!.activity.contains { $0.text.contains("qapass") }
        QA.expect("Privacy", "A password inside a web address stays out of the audit log and the activity list",
                  !leaked && app.data.audit.contains { $0.detail.contains("page2?d=login") }, "searched \(app.data.audit.count) audit entries and device 1's activity list")

        // Deleting one test run also deletes its screenshot files.
        let run = try await app.tests.runCompatibility(url: Fixture.base + "/page2?d=delete-run", deviceIDs: [1], actor: .user)
        let shotNames = run.results.compactMap(\.screenshotFile)
        let shotURLs = shotNames.map { SecureStore.screenshotDirectory.appendingPathComponent($0) }
        let shotsExisted = !shotURLs.isEmpty && shotURLs.allSatisfy { fileExists($0) }
        if let index = app.data.testRuns.firstIndex(where: { $0.id == run.id }) { app.deleteTestRuns(at: IndexSet(integer: index)) }
        let runGone = !app.data.testRuns.contains { $0.id == run.id }
        let shotsGone = shotURLs.allSatisfy { !fileExists($0) }
        if shotsExisted || Env.hasRealWindow {
            QA.expect("Privacy", "Deleting one test run also deletes its screenshot files", shotsExisted && runGone && shotsGone,
                      "\(shotNames.count) screenshot file(s) existed: \(shotsExisted); run removed: \(runGone); files removed: \(shotsGone)")
        } else {
            QA.record("Privacy", "Deleting one test run also deletes its screenshot files", "BLOCKED", "This test host has no app window, so the run had no screenshot to delete (run removed: \(runGone)).")
        }

        // Old files that belong to no test run follow the retention time.
        let oldFile = SecureStore.downloadDirectory.appendingPathComponent("qa-old-download.txt")
        let newFile = SecureStore.downloadDirectory.appendingPathComponent("qa-new-download.txt")
        try Data("old".utf8).write(to: oldFile)
        try Data("new".utf8).write(to: newFile)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-40 * 86_400)], ofItemAtPath: oldFile.path)
        let keepDays = app.data.settings.retentionDays
        app.data.settings.retentionDays = 30
        app.purgeExpired()
        QA.expect("Privacy", "Retention also deletes old files that belong to no test run", !fileExists(oldFile) && fileExists(newFile),
                  "40-day-old file removed: \(!fileExists(oldFile)); new file kept: \(fileExists(newFile))")
        app.data.settings.retentionDays = keepDays
        try? FileManager.default.removeItem(at: newFile)

        // Deleting the audit log also deletes copies that were exported as CSV files.
        let exported = SecureStore.reportDirectory.appendingPathComponent("DeviceLab-Audit-qa-test.csv")
        let otherReport = SecureStore.reportDirectory.appendingPathComponent("qa-other-report.md")
        try Data("date,actor,action".utf8).write(to: exported)
        try Data("# report".utf8).write(to: otherReport)
        app.deleteAuditLog()
        QA.expect("Privacy", "Deleting the audit log also deletes its exported CSV copies, and nothing else",
                  !fileExists(exported) && fileExists(otherReport) && !app.data.audit.contains { $0.detail.contains("page2?d=login") },
                  "CSV removed: \(!fileExists(exported)); other report kept: \(fileExists(otherReport)); \(app.data.audit.count) audit entries left")
        try? FileManager.default.removeItem(at: otherReport)

        // A saved-data file that cannot be read is put aside, never silently replaced.
        app.saveNow()
        let good = try Data(contentsOf: SecureStore.stateFile)
        let garbage = Data("this is not a DeviceLab data file".utf8)
        try garbage.write(to: SecureStore.stateFile, options: .atomic)
        let fresh = SecureStore.load()
        let folder = SecureStore.baseDirectory
        let aside = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix("state-unreadable-") }
        let asideData = aside.first.flatMap { FileManager.default.contents(atPath: folder.appendingPathComponent($0).path) }
        let warning = SecureStore.loadProblem ?? ""
        QA.expect("Saved data", "A data file that cannot be read is put aside with a plain warning, never silently replaced",
                  !warning.isEmpty && !SecureStore.savingPaused && aside.count == 1 && asideData == garbage && !fileExists(SecureStore.stateFile)
                    && fresh.testRuns.isEmpty && fresh.authorizedDomains.isEmpty,
                  "put aside: \(aside); warning: \(warning)")
        try good.write(to: SecureStore.stateFile, options: [.atomic, .completeFileProtection])
        for name in aside { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
        let back = SecureStore.load()
        QA.expect("Saved data", "Good data loads again without a warning", SecureStore.loadProblem == nil && back.authorizedDomains == app.data.authorizedDomains && !back.authorizedDomains.isEmpty,
                  "\(back.authorizedDomains.count) authorized domain(s) read back")
        app.saveNow()

        // The iPhone is kept awake while a test runs, and only then.
        if Env.hasRealWindow, let application = UIApplication.value(forKey: "sharedApplication") as? UIApplication {
            let job = Task { try? await app.tests.runCompatibility(url: Fixture.base + "/links", deviceIDs: [1, 2, 3], actor: .user) }
            let awake = await Env.wait(6) { app.tests.isRunning && application.isIdleTimerDisabled }
            _ = await job.value
            let relaxed = await Env.wait(6) { !app.tests.isRunning && !application.isIdleTimerDisabled }
            QA.expect("Power", "The iPhone is kept awake while a test runs, and only then", awake && relaxed, "awake during the test: \(awake); normal again afterwards: \(relaxed)")
        } else {
            QA.record("Power", "The iPhone is kept awake while a test runs, and only then", "BLOCKED", "This test host has no app window, so the screen-lock setting cannot be observed.")
        }
    }
}
