import Foundation
import SwiftUI
import UIKit
import Combine

enum AppTab: Hashable { case dashboard, devices, claude, tests, privacy }

/// The application's single source of truth: persisted data, the five live
/// device runtimes, and every operation the UI and Claude can perform.
@MainActor
final class AppState: ObservableObject {
    @Published var data: AppData {
        didSet {
            scheduleSave()
            // Device identity simulation follows the authorized-domains list at once, in every open tab.
            if data.authorizedDomains != oldValue.authorizedDomains { for runtime in runtimes { runtime.setIdentityHosts(data.authorizedDomains) } }
        }
    }
    let runtimes: [DeviceRuntime]
    @Published var selectedTab: AppTab = .dashboard
    @Published var devicePath: [Int] = []
    @Published var banner: String?
    /// Set at start when the saved data could not be read; shown once so nothing is lost silently.
    @Published var startupProblem: String?

    lazy var tests = TestRunner(app: self)
    lazy var claude = ClaudeController(app: self)
    private var saveTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []
    /// Remote browsers that were still open when the app last stopped (closed again at start).
    private var leftoverRealSessions: [OpenRealSession] = []
    /// True when the saved settings could not be read at start: the retention time in memory is then only
    /// the default, and files must not be deleted by age on that basis.
    private var retentionIsDefaultOnly = false
    /// When tests and Claude loaded pages, per authorized domain (for the polite rate limit).
    var automatedLoads: [String: [Date]] = [:]

    init() {
        SecureStore.cleanUpAfterReinstall()
        let loaded = SecureStore.load()
        SecureStore.excludeFromBackup()
        data = loaded
        runtimes = loaded.configs.map { DeviceRuntime(config: $0) }
        for runtime in runtimes { runtime.setIdentityHosts(loaded.authorizedDomains) }
        // Re-publish runtime changes so dashboard numbers stay live.
        for runtime in runtimes {
            runtime.objectWillChange
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.objectWillChange.send() }
                .store(in: &cancellables)
        }
        leftoverRealSessions = loaded.openRealSessions ?? []
        startupProblem = SecureStore.loadProblem
        retentionIsDefaultOnly = SecureStore.loadProblem != nil
        purgeExpired()
        if !leftoverRealSessions.isEmpty { Task { await self.closeLeftoverRealSessions() } }
        Task { await self.refreshOwnerMode() }
    }

    // MARK: Persistence

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard let self, !Task.isCancelled else { return }
            self.saveNow()
        }
    }

    func saveNow() {
        // The saved data could not be unlocked at start: leave the file on disk exactly as it is.
        guard !SecureStore.savingPaused else { return }
        // Remember which remote browsers are open, so they can be closed if the app is killed.
        let open = runtimes.compactMap { $0.real.sessionRecord } + runtimes.compactMap { $0.phone.sessionRecord } + leftoverRealSessions
        if (data.openRealSessions ?? []) != open { data.openRealSessions = open.isEmpty ? nil : open }
        do { try SecureStore.save(data) } catch { banner = "Could not save: \(error.localizedDescription)" }
    }

    /// Closes remote browsers that an earlier run of the app left open (the app was closed or stopped
    /// while they were connected), so they do not pile up on the computer or service that runs them.
    func closeLeftoverRealSessions() async {
        let leftovers = leftoverRealSessions
        guard !leftovers.isEmpty else { return }
        for leftover in leftovers {
            let credentials = data.configs.compactMap(\.realEngine).first { $0.hubURL == leftover.hubURL }
                ?? data.configs.compactMap(\.phone).first { $0.appiumURL == leftover.hubURL }
                    .map { RealEngine(hubURL: $0.appiumURL, username: $0.username, accessKey: $0.accessKey, certificatePin: $0.certificatePin) }
            await RealSession.close(leftover, credentials: credentials)
        }
        leftoverRealSessions.removeAll { leftovers.contains($0) }
        log(.system, "Real browser", "Closed \(leftovers.count) remote browser(s) that were left open when the app last stopped")
        saveNow()
    }

    // MARK: Lookup

    func runtime(_ id: Int) -> DeviceRuntime? { runtimes.first { $0.id == id } }
    func config(_ id: Int) -> EnvironmentConfig? { data.configs.first { $0.id == id } }

    func requireRuntime(_ id: Int) throws -> DeviceRuntime {
        guard let r = runtime(id) else { throw LabError("There is no device \(id). Devices are numbered 1 to 5.") }
        return r
    }

    // MARK: Audit log

    func log(_ actor: Actor, _ action: String, device: Int? = nil, _ detail: String, success: Bool = true) {
        data.audit.insert(AuditEntry(actor: actor, action: action, deviceID: device, detail: detail, success: success), at: 0)
        if data.audit.count > 2000 { data.audit.removeLast(data.audit.count - 2000) }
    }

    func recordCommand(_ text: String, outcome: String, success: Bool) {
        data.commands.insert(CommandRecord(text: text, outcome: outcome, success: success), at: 0)
        if data.commands.count > 300 { data.commands.removeLast(data.commands.count - 300) }
    }

    // MARK: Authorized domains

    /// Brings what the user typed down to a host name: "https://shop.example.com/cart", "*.example.com",
    /// "example.com:8443" and "192.168.1.20:3000" all work. Ports are not part of the rule.
    static func cleanDomain(_ input: String) -> String? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix("*.") { text.removeFirst(2) }
        if let url = URL(string: text.contains("://") ? text : "http://" + text), let host = url.host, !host.isEmpty { text = host }
        if text.hasPrefix("*.") { text.removeFirst(2) }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !text.isEmpty, !text.contains(" "), !text.contains("/"), !text.contains(":") else { return nil }
        guard text.contains(".") || text == "localhost" else { return nil }
        return text
    }

    func addAuthorizedDomain(_ input: String) -> Bool {
        guard let domain = Self.cleanDomain(input) else { return false }
        if !data.authorizedDomains.contains(domain) {
            data.authorizedDomains.append(domain)
            data.authorizedDomains.sort()
            log(.user, "Authorize domain", "Confirmed permission to test \(domain) and its subdomains")
        }
        return true
    }

    func removeAuthorizedDomain(_ domain: String) {
        data.authorizedDomains.removeAll { $0 == domain }
        let hadOwnerMode = data.domainPolicies?[domain]?.ownerModeOn == true
        data.domainPolicies?.removeValue(forKey: domain)
        automatedLoads.removeValue(forKey: domain)
        log(.user, "Remove domain", domain)
        if hadOwnerMode { Task { await self.refreshOwnerMode() } }
    }

    func isAuthorized(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return data.authorizedDomains.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    // MARK: Device operations

    func openDevice(_ id: Int) {
        selectedTab = .devices
        devicePath = [id]
    }

    func startSession(_ id: Int, actor: Actor) async throws {
        let r = try requireRuntime(id)
        if r.isActive { return }
        do {
            try await r.start()
            log(actor, "Start session", device: id, "Session started")
        } catch {
            log(actor, "Start session", device: id, error.localizedDescription, success: false)
            throw error
        }
    }

    func restartSession(_ id: Int, actor: Actor) async throws {
        let r = try requireRuntime(id)
        do {
            try await r.restart()
            log(actor, "Restart session", device: id, "Session restarted")
        } catch {
            log(actor, "Restart session", device: id, error.localizedDescription, success: false)
            throw error
        }
    }

    func stopSession(_ id: Int, actor: Actor) throws {
        let r = try requireRuntime(id)
        r.stop()
        log(actor, "Stop session", device: id, "Session stopped")
        if r.real.state != .off { Task { await self.disconnectReal(id, actor: actor) } }
        if r.phone.state != .off { Task { await self.disconnectPhone(id, actor: actor) } }
    }

    /// Tests and Claude may only load pages on authorized domains. For a while after one of their
    /// actions the tab refuses to leave those domains, for example through a redirect.
    func guardAutomation(_ tab: BrowserTab, seconds: TimeInterval = 30) {
        tab.guardNavigations(for: seconds) { [weak self] url in self?.isAuthorized(url) ?? false }
    }

    func navigate(_ id: Int, to url: URL, actor: Actor, wait: Bool) async throws -> LoadOutcome? {
        let r = try requireRuntime(id)
        let config = r.config
        let tab = try await r.ensureTab()
        // The user may browse anywhere by hand; Claude stays on the authorized domains.
        if actor == .user { tab.clearNavigationGuard() } else { guardAutomation(tab, seconds: config.testingProfile.loadTimeout + 30) }
        if r.routeBlocked, let proxy = config.proxy {
            let message = "Device \(id)'s proxy \(proxy.displayText) can't be reached, so its traffic is blocked to keep your real IP address hidden. Start the proxy, or change or remove the route in device settings."
            log(actor, "Navigate", device: id, "\(url.absoluteString.withoutLogin): \(message)", success: false)
            throw LabError(message)
        }
        do { try checkAutomatedRate(url, actor: actor) } catch {
            log(actor, "Navigate", device: id, "\(url.absoluteString.withoutLogin): \(error.localizedDescription)", success: false)
            throw error
        }
        if !wait {
            tab.open(url)
            log(actor, "Navigate", device: id, url.absoluteString.withoutLogin)
            return nil
        }
        do {
            let outcome = try await tab.load(url, timeout: config.testingProfile.loadTimeout)
            if actor != .user, let landed = outcome.finalURL.flatMap({ URL(string: $0) }), landed.scheme?.hasPrefix("http") == true, !isAuthorized(landed) {
                // Safety net: the page ended up on a site that is not authorized. Leave it.
                tab.open(URL(string: "about:blank")!)
                throw LabError("The page moved on to \(landed.host ?? landed.absoluteString), which is not on your authorized-domains list, so it was closed.")
            }
            log(actor, "Navigate", device: id, "\(url.absoluteString.withoutLogin) → HTTP \(outcome.httpStatus.map(String.init) ?? "n/a")")
            return outcome
        } catch {
            let reason = error.localizedDescription.replacingOccurrences(of: url.absoluteString, with: url.absoluteString.withoutLogin)
            log(actor, "Navigate", device: id, "\(url.absoluteString.withoutLogin): \(reason)", success: false)
            throw error
        }
    }

    // MARK: Real browser engine (remote, over WebDriver)

    func connectReal(_ id: Int, actor: Actor) async throws {
        let r = try requireRuntime(id)
        do {
            try await r.real.connect(config: r.config)
            r.real.useTrafficBridge(data.settings.bridge)
            r.touch("Real browser connected: \(r.real.engineSummary)")
            log(actor, "Real browser", device: id, "Connected \(r.config.realEngine?.displayText ?? ""): \(r.real.engineSummary)")
            saveNow()
        } catch {
            r.touch("Real browser could not connect: \(error.localizedDescription)", isError: true)
            log(actor, "Real browser", device: id, error.localizedDescription, success: false)
            throw error
        }
    }

    func disconnectReal(_ id: Int, actor: Actor) async {
        guard let r = runtime(id), r.real.state != .off else { return }
        await r.real.disconnect()
        r.touch("Real browser disconnected")
        log(actor, "Real browser", device: id, "Disconnected")
    }

    /// Opens a page in the device's real browser, connecting it first if needed.
    func navigateReal(_ id: Int, to url: URL, actor: Actor) async throws -> RealLoad {
        let r = try requireRuntime(id)
        // Chrome in device mode carries this device's simulated profile, so it only opens sites inside the identity scope.
        if r.config.realEngine?.kind == .chromeProfile, let host = url.host, !host.isEmpty, !IdentityScope.allows(host: host, authorized: data.authorizedDomains) {
            let error = LabError("\(host) is not on your authorized-domains list. The real browser of device \(id) shows a simulated device profile, which is only for sites you own or may test and for test addresses on your own network. Add the site under Privacy → Authorized domains, or use a real phone or browser with its own identity.")
            log(actor, "Real browser navigate", device: id, "\(url.absoluteString.withoutLogin): \(error.message)", success: false)
            throw error
        }
        if !r.real.isConnected { try await connectReal(id, actor: actor) }
        do {
            try checkAutomatedRate(url, actor: actor)
            let load: RealLoad
            do {
                load = try await r.real.open(url, timeout: r.config.testingProfile.loadTimeout)
            } catch {
                // The remote side may have ended the session while the app was idle: connect once more and try again.
                guard r.real.sessionEnded else { throw error }
                try await connectReal(id, actor: actor)
                load = try await r.real.open(url, timeout: r.config.testingProfile.loadTimeout)
            }
            if actor != .user, let landed = URL(string: load.finalURL), landed.scheme?.hasPrefix("http") == true, !isAuthorized(landed) {
                // Safety net, as for the built-in browser: tests and Claude do not stay on a site that is not authorized.
                _ = try? await r.real.open(URL(string: "about:blank")!, timeout: 15)
                throw LabError("The real browser moved on to \(landed.host ?? "another site"), which is not on your authorized-domains list, so that page was closed.")
            }
            log(actor, "Real browser navigate", device: id, "\(url.absoluteString.withoutLogin) → \(load.title)")
            return load
        } catch {
            log(actor, "Real browser navigate", device: id, "\(url.absoluteString.withoutLogin): \(error.localizedDescription)", success: false)
            throw error
        }
    }

    func screenshotReal(_ id: Int, actor: Actor) async throws -> URL {
        let r = try requireRuntime(id)
        let png = try await r.real.screenshotPNG()
        let url = SecureStore.screenshotDirectory.appendingPathComponent("D\(id)-real-\(Self.fileStamp()).png")
        try SecureStore.writeProtected(png, to: url)
        log(actor, "Real browser screenshot", device: id, url.lastPathComponent)
        return url
    }

    /// Connects every real browser and phone that is set up, all at once. Returns what could not connect.
    @discardableResult
    func connectAllGenuine(actor: Actor) async -> [String] {
        var problems: [String] = []
        await withTaskGroup(of: String?.self) { group in
            for r in runtimes {
                if r.config.realEngine?.isValid == true, !r.real.isConnected {
                    group.addTask { @MainActor in
                        do { try await self.connectReal(r.id, actor: actor); return nil } catch { return "Device \(r.id) real browser: \(error.localizedDescription)" }
                    }
                }
                if r.config.phone?.isValid == true, !r.phone.isConnected {
                    group.addTask { @MainActor in
                        do { try await self.connectPhone(r.id, actor: actor); return nil } catch { return "Device \(r.id) phone: \(error.localizedDescription)" }
                    }
                }
            }
            for await problem in group { if let problem { problems.append(problem) } }
        }
        if !problems.isEmpty { banner = problems.sorted().joined(separator: "\n") }
        return problems.sorted()
    }

    func disconnectAllGenuine(actor: Actor) async {
        for r in runtimes {
            await disconnectReal(r.id, actor: actor)
            await disconnectPhone(r.id, actor: actor)
        }
    }

    // MARK: Phones plugged into the user's computer (DeviceLab Bridge)

    @Published var bridgeDevices: [BridgeDevice] = []
    /// Serials that were connected earlier and are not any more.
    @Published var bridgeGone: [String] = []
    @Published var bridgeStatus = ""
    @Published var bridgeBusy = false

    /// Asks the bridge which phones are connected right now. Returns false (with the reason in `bridgeStatus`) when it could not.
    /// The authorized page each simulator was last opened on by native touch (not saved).
    var simulatorTouchPages: [Int: URL] = [:]

    @discardableResult
    func refreshBridge(actor: Actor) async -> Bool {
        guard let link = data.settings.bridge, link.isValid else {
            bridgeStatus = data.settings.bridge?.transportProblem ?? data.settings.bridge?.pinProblem ?? "Enter the bridge's address and key first."
            bridgeDevices = []
            return false
        }
        bridgeBusy = true
        defer { bridgeBusy = false }
        do {
            let listing = try await DeviceBridgeClient(link: link).devices()
            bridgeDevices = listing.devices
            bridgeGone = listing.noLongerConnected
            let online = listing.devices.filter(\.isOnline)
            bridgeStatus = listing.devices.isEmpty ? "The bridge answered. No phone is connected to that computer."
                : "\(online.count) of \(listing.devices.count) connected device(s) ready: \(online.filter(\.isPhysical).count) physical, \(online.count - online.filter(\.isPhysical).count) virtual."
            log(actor, "Bridge", "Asked the \(link.displayText) for its devices: \(listing.devices.count) found")
            return true
        } catch {
            bridgeDevices = []
            bridgeStatus = error.localizedDescription
            log(actor, "Bridge", "The \(link.displayText) could not be asked: \(error.localizedDescription)", success: false)
            return false
        }
    }

    /// Links a phone the bridge found to one of the five devices: its own browser, and for Android also the
    /// whole phone (apps). The device keeps its emulation; this only adds the genuine side.
    func linkBridgeDevice(_ device: BridgeDevice, to id: Int, actor: Actor) async throws {
        guard let link = data.settings.bridge, link.isValid else { throw LabError("Set up the bridge first.") }
        guard var config = config(id) else { throw LabError("There is no device \(id).") }
        guard device.isOnline else { throw LabError("This phone is \(device.state). \(device.advice)") }
        if let other = data.configs.first(where: { $0.id != id && ($0.realEngine?.hubURL.contains("/d/\(device.id)/") == true || $0.phone?.deviceSerial == device.id) }) {
            throw LabError("This phone is already linked to device \(other.id). One phone can only be one device.")
        }
        guard let browser = DeviceBridgeClient.browserLink(link, device) else { throw LabError("The bridge offers no browser for this phone.") }
        await disconnectReal(id, actor: actor)
        await disconnectPhone(id, actor: actor)
        config.realEngine = browser
        config.phone = DeviceBridgeClient.phoneLink(link, device)
        await updateConfig(config, actor: actor, summary: "Linked to \(device.kindText.lowercased()) \(device.title) (\(device.id)) through the bridge")
    }

    func bridgeScreenshot(_ device: BridgeDevice) async throws -> Data {
        guard let link = data.settings.bridge, link.isValid else { throw LabError("Set up the bridge first.") }
        return try await DeviceBridgeClient(link: link).screenshot(of: device.id)
    }

    // MARK: Real finger input on the iOS Simulator (Apple XCUITest, through the bridge)

    /// The label every result of this input carries, so that it is never mistaken for driver or script input.
    static let nativeTouchInput = "Apple XCUITest finger/keyboard input in the iOS Simulator (native, through the bridge)"

    /// The simulator a device is linked to through the bridge, if any.
    func linkedSimulator(_ id: Int) -> String? {
        guard let hub = config(id)?.realEngine?.hubURL, let range = hub.range(of: "/d/"), hub.hasSuffix("/safari"),
              config(id)?.realEngine?.customCapabilities.contains("\"safari:useSimulator\":true") == true else { return nil }
        return String(hub[range.upperBound...].dropLast("/safari".count))
    }

    /// One native touch action on the simulator linked to device `id`.
    /// Actions: open (url), tap (label, or x and y in screen points), type (text), swipe (x1,y1,x2,y2), status, screen_names, stop.
    /// In this mode no WebDriver session exists, so the website is not told that the visit is automated and the
    /// test tag cannot be added. It is therefore limited to websites on the user's authorized list.
    func simulatorTouch(_ id: Int, action: String, input: [String: Any], actor: Actor) async throws -> [String: Any] {
        guard let link = data.settings.bridge, link.isValid else { throw LabError("Set up the bridge first (Dashboard → Phones on my computer).") }
        guard let udid = linkedSimulator(id) else {
            throw LabError("Device \(id) is not linked to an iOS Simulator through the bridge. Native touch works on the simulator; link one under Phones on my computer.")
        }
        let bridge = DeviceBridgeClient(link: link)
        var out: [String: Any]
        switch action {
        case "open":
            guard let text = input["url"] as? String, let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { throw LabError("Give a web address.") }
            guard isAuthorized(url) else {
                log(actor, "Simulator touch: blocked", device: id, "\(url.host ?? "that site") is not on the authorized list", success: false)
                throw LabError("\(url.host ?? "That site") is not on your list of authorized domains. Native touch does not tell the website that the visit is automated, so it only runs on sites you have confirmed as yours (Privacy → Authorized domains).")
            }
            // Safari listens to fingers only while its driver is not holding the page.
            if runtime(id)?.real.isConnected == true { await disconnectReal(id, actor: actor) }
            try await bridge.touchOpen(udid, url)
            _ = try? await bridge.touch(udid, "activate")
            simulatorTouchPages[id] = url
            out = ["opened": url.absoluteString]
        case "status":
            out = try await bridge.touchStatus(udid)
        case "stop":
            try await bridge.touchStop(udid)
            simulatorTouchPages[id] = nil
            out = ["stopped": true]
        case "tap", "type", "swipe", "screen_names":
            guard simulatorTouchPages[id] != nil else { throw LabError("Open an authorized page with the open action first.") }
            if runtime(id)?.real.isConnected == true {
                throw LabError("The Safari driver session of device \(id) is connected. Safari ignores fingers while its driver holds the page; disconnect the real browser first.")
            }
            switch action {
            case "tap":
                if let label = input["label"] as? String, !label.isEmpty { out = try await bridge.touchTap(udid, label: label) }
                else if let x = JSONValue.double(input["x"]), let y = JSONValue.double(input["y"]) { out = try await bridge.touchTap(udid, x: x, y: y) }
                else { throw LabError("Give a label, or x and y in screen points.") }
            case "type":
                guard let text = input["text"] as? String, !text.isEmpty, text.count <= 500 else { throw LabError("Give the text to type (up to 500 characters).") }
                out = try await bridge.touchType(udid, text)
            case "swipe":
                guard let x1 = JSONValue.double(input["x1"]), let y1 = JSONValue.double(input["y1"]), let x2 = JSONValue.double(input["x2"]), let y2 = JSONValue.double(input["y2"]) else {
                    throw LabError("Give x1, y1, x2 and y2 in screen points.")
                }
                out = try await bridge.touchSwipe(udid, from: (x1, y1), to: (x2, y2))
            default:
                out = ["untrusted_screen_names": String(try await bridge.touchTree(udid).prefix(6000))]
            }
        default:
            throw LabError("Unknown touch action \(action).")
        }
        out["input_done_by"] = Self.nativeTouchInput
        out["simulator"] = udid
        out["note"] = "A virtual iPhone (Apple's iOS Simulator), not a handset. The website is not told that this visit is automated."
        log(actor, "Simulator touch", device: id, "\(action) on simulator \(udid.prefix(8))…")
        return out
    }

    // MARK: Android phone with apps (remote, over Appium)

    func connectPhone(_ id: Int, actor: Actor) async throws {
        let r = try requireRuntime(id)
        do {
            try await r.phone.connect(config: r.config)
            r.touch("Phone connected: \(r.phone.summary)")
            log(actor, "Phone", device: id, "Connected \(r.config.phone?.displayText ?? ""): \(r.phone.summary)")
            saveNow()
        } catch {
            r.touch("Phone could not connect: \(error.localizedDescription)", isError: true)
            log(actor, "Phone", device: id, error.localizedDescription, success: false)
            throw error
        }
    }

    func disconnectPhone(_ id: Int, actor: Actor) async {
        guard let r = runtime(id), r.phone.state != .off else { return }
        await r.phone.disconnect()
        r.touch("Phone disconnected")
        log(actor, "Phone", device: id, "Disconnected")
        saveNow()
    }

    /// Runs one action on the device's phone, connecting it first if needed (and once more if the
    /// session had ended meanwhile), and writes it to the audit log.
    @discardableResult
    func phoneAction<T>(_ id: Int, actor: Actor, _ name: String, _ detail: String, _ body: (PhoneController) async throws -> T) async throws -> T {
        let r = try requireRuntime(id)
        if !r.phone.isConnected { try await connectPhone(id, actor: actor) }
        do {
            let value: T
            do {
                value = try await body(r.phone)
            } catch {
                guard r.phone.sessionEnded else { throw error }
                try await connectPhone(id, actor: actor)
                value = try await body(r.phone)
            }
            log(actor, "Phone: \(name)", device: id, detail)
            return value
        } catch {
            log(actor, "Phone: \(name)", device: id, "\(detail.isEmpty ? "" : detail + ": ")\(error.localizedDescription)", success: false)
            throw error
        }
    }

    /// Opens a web address on the phone. Tests and Claude may only open authorized domains.
    func openLinkOnPhone(_ id: Int, url: URL, actor: Actor) async throws {
        if actor != .user, !isAuthorized(url) {
            let message = "\(url.host ?? url.absoluteString) is not on your authorized-domains list."
            log(actor, "Phone: open link", device: id, message, success: false)
            throw LabError(message)
        }
        do { try checkAutomatedRate(url, actor: actor) } catch {
            log(actor, "Phone: open link", device: id, error.localizedDescription, success: false)
            throw error
        }
        try await phoneAction(id, actor: actor, "open link", url.absoluteString.withoutLogin) { try await $0.openLink(url) }
    }

    func screenshotPhone(_ id: Int, actor: Actor) async throws -> URL {
        let png = try await phoneAction(id, actor: actor, "screenshot", "") { try await $0.screenshotPNG() }
        let url = SecureStore.screenshotDirectory.appendingPathComponent("D\(id)-phone-\(Self.fileStamp()).png")
        try SecureStore.writeProtected(png, to: url)
        log(actor, "Phone screenshot", device: id, url.lastPathComponent)
        return url
    }

    func updateConfig(_ config: EnvironmentConfig, actor: Actor, summary: String) async {
        guard let index = data.configs.firstIndex(where: { $0.id == config.id }) else { return }
        data.configs[index] = config
        await runtime(config.id)?.apply(config)
        log(actor, "Configure", device: config.id, summary)
    }

    func screenshot(_ id: Int, actor: Actor) async throws -> URL {
        let r = try requireRuntime(id)
        guard r.isActive, let tab = r.activeTab else { throw LabError("Device \(id) has no active session. Start it first.") }
        guard let image = await tab.snapshot(), let png = image.pngData() else {
            throw LabError("WebKit returned no image for device \(id).", recoverable: true)
        }
        let url = SecureStore.screenshotDirectory.appendingPathComponent("D\(id)-\(Self.fileStamp()).png")
        try SecureStore.writeProtected(png, to: url)
        r.touch("Screenshot saved")
        log(actor, "Screenshot", device: id, url.lastPathComponent)
        return url
    }

    func clearWebsiteData(_ id: Int, actor: Actor) async {
        guard let r = runtime(id) else { return }
        await r.clearWebsiteData()
        log(actor, "Delete session data", device: id, "Cookies, storage and cache deleted")
    }

    static func fileStamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss-SSS"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: Date())
    }

    // MARK: Data retention and deletion

    func purgeExpired() {
        guard data.settings.retentionDays > 0 else { return }
        let cutoff = Date().addingTimeInterval(-Double(data.settings.retentionDays) * 86_400)
        let oldRuns = data.testRuns.filter { $0.date < cutoff }
        for run in oldRuns { deleteFiles(of: run) }
        data.testRuns.removeAll { $0.date < cutoff }
        data.audit.removeAll { $0.date < cutoff }
        data.commands.removeAll { $0.date < cutoff }
        // Files that belong to no test run (screenshots taken by hand or from the real browser, reports,
        // recordings, downloads) follow the same retention time.
        // Not while the saved settings could not be read: the user's own retention choice is unknown then.
        guard !retentionIsDefaultOnly else { return }
        for folder in [SecureStore.screenshotDirectory, SecureStore.reportDirectory, SecureStore.recordingDirectory, SecureStore.downloadDirectory] {
            Self.deleteFiles(olderThan: cutoff, in: folder)
        }
    }

    private func deleteFiles(of run: TestRun) {
        for result in run.results {
            for file in [result.screenshotFile, result.realEngine?.screenshotFile].compactMap({ $0 }) {
                try? FileManager.default.removeItem(at: SecureStore.screenshotDirectory.appendingPathComponent(file))
            }
        }
    }

    private static func deleteFiles(olderThan cutoff: Date, in folder: URL) {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys)) else { return }
        for file in files {
            guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true,
                  let changed = values.contentModificationDate, changed < cutoff else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    func deleteAllTestResults() {
        data.testRuns.removeAll()
        SecureStore.wipeFolder(SecureStore.screenshotDirectory)
        SecureStore.wipeFolder(SecureStore.reportDirectory)
        SecureStore.wipeFolder(SecureStore.recordingDirectory)
        SecureStore.wipeFolder(SecureStore.downloadDirectory)
        for r in runtimes { r.downloads.removeAll() }
        log(.user, "Delete data", "All test results, screenshots, reports, recordings and downloads deleted")
    }

    /// Removes test runs chosen in the list, together with their screenshot files.
    func deleteTestRuns(at offsets: IndexSet) {
        for index in offsets where data.testRuns.indices.contains(index) { deleteFiles(of: data.testRuns[index]) }
        data.testRuns.remove(atOffsets: offsets)
        log(.user, "Delete data", "Deleted test run(s) and their screenshots")
    }

    func deleteAuditLog() {
        data.audit.removeAll()
        data.commands.removeAll()
        // Copies of the log that were exported as CSV files go too.
        let exports = (try? FileManager.default.contentsOfDirectory(at: SecureStore.reportDirectory, includingPropertiesForKeys: nil)) ?? []
        for file in exports where file.lastPathComponent.hasPrefix("DeviceLab-Audit-") { try? FileManager.default.removeItem(at: file) }
        log(.user, "Delete data", "Audit log and command history cleared")
    }

    func factoryReset() async {
        for r in runtimes {
            await r.clearWebsiteData(); r.stop(); await r.real.disconnect(); await r.phone.disconnect()
            r.downloads.removeAll(); r.activity.removeAll(); r.consoleLog.removeAll()
        }
        leftoverRealSessions.removeAll()
        claude.clearConversation()
        SecureStore.wipeEverything()
        claude.refreshKeyState()
        data = AppData()
        startupProblem = nil
        retentionIsDefaultOnly = false
        automatedLoads.removeAll()
        await refreshOwnerMode()
        for r in runtimes { if let c = config(r.id) { await r.apply(c) } }
        saveNow()
        banner = "All DeviceLab data was deleted."
    }

    // MARK: Dashboard numbers

    var activeCount: Int { runtimes.filter { $0.isActive }.count }
    var openTabCount: Int { runtimes.reduce(0) { $0 + $1.tabs.count } }
    var allResults: [DeviceTestResult] { data.testRuns.flatMap { $0.results } }
    var failedTests: Int { allResults.filter { $0.verdict == .failed }.count }
    var completedTests: Int { allResults.count }
}
