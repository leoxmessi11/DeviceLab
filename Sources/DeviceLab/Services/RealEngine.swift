import Foundation
import UIKit

/// One device's genuine remote browser, as the app shows it. It runs a `RealSession` (WebDriver.swift)
/// and keeps the picture, address and status for the screen. Shows what a real engine does with the
/// page, next to the built-in WebKit emulation. Everything shown comes from the remote browser itself.
@MainActor
final class RealBrowser: ObservableObject {
    enum State: String { case off = "Off", connecting = "Connecting", connected = "Connected", failed = "Failed" }

    @Published private(set) var state: State = .off
    @Published private(set) var screenshot: UIImage?
    @Published private(set) var urlText = ""
    @Published private(set) var title = ""
    @Published private(set) var lastError: String?
    @Published private(set) var busy = false
    /// What the service says it started, e.g. "chrome 131.0 on mac".
    @Published private(set) var engineSummary = ""
    /// Settings of the device profile that were applied in the real browser.
    @Published private(set) var applied: [String] = []
    /// Settings that could not be applied (with the reason).
    @Published private(set) var notApplied: [String] = []

    private var session: RealSession?
    private var connectedEngine: RealEngine?
    /// Counts connects and disconnects, so a slow connect that was cancelled meanwhile is thrown away.
    private var generation = 0

    var isConnected: Bool { state == .connected }
    var browserName: String { session?.browserName ?? "" }
    var platformName: String { session?.platformName ?? "" }
    var browserVersion: String { session?.browserVersion ?? "" }

    func connect(config: EnvironmentConfig) async throws {
        guard let engine = config.realEngine, engine.isValid else {
            throw LabError("Device \(config.id) has no real browser set up. Add one in the device settings.")
        }
        if isConnected && connectedEngine == engine { return }
        if state == .connecting { throw LabError("The real browser of device \(config.id) is already starting. Wait a moment.", recoverable: true) }
        await disconnect()
        state = .connecting
        lastError = nil
        generation += 1
        let mine = generation
        do {
            let started = try await RealSession.start(config: config)
            guard mine == generation else {
                // Disconnected or reconfigured while the browser was starting: close the new browser again.
                await started.end()
                throw LabError("The real browser was stopped while it was starting.", recoverable: true)
            }
            session = started
            connectedEngine = engine
            applied = started.applied
            notApplied = started.notApplied
            engineSummary = started.summary
            state = .connected
        } catch {
            if mine == generation {
                session = nil
                state = .failed
                lastError = error.localizedDescription
            }
            throw error
        }
    }

    func disconnect() async {
        generation += 1
        let old = session
        session = nil
        connectedEngine = nil
        screenshot = nil
        urlText = ""; title = ""; engineSummary = ""
        applied = []; notApplied = []
        state = .off
        if let old { await old.end() }
    }

    private func work<T>(_ body: (RealSession) async throws -> T) async throws -> T {
        guard let session, isConnected else { throw LabError("The real browser is not connected. Connect it first.") }
        busy = true
        defer { busy = false }
        do {
            let value = try await body(session)
            lastError = nil
            return value
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    @discardableResult
    func open(_ url: URL, timeout: TimeInterval = 60) async throws -> RealLoad {
        let load = try await work { try await $0.open(url, timeout: timeout) }
        urlText = load.finalURL
        title = load.title
        await updateScreenshot()
        return load
    }

    /// Reads the address, title and a fresh picture from the real browser.
    func refreshView() async {
        guard let session, isConnected else { return }
        if let url = try? await session.currentURL() { urlText = url }
        if let text = try? await session.title() { title = text }
        await updateScreenshot()
    }

    private func updateScreenshot() async {
        guard let session, isConnected else { return }
        if let data = try? await session.screenshotPNG(), let image = UIImage(data: data), self.session === session { screenshot = image }
    }

    func screenshotPNG() async throws -> Data {
        let data = try await work { try await $0.screenshotPNG() }
        if let image = UIImage(data: data) { screenshot = image }
        return data
    }

    func evaluate(_ script: String, args: [Any] = []) async throws -> Any {
        try await work { try await $0.evaluate(script, args: args) }
    }

    func back() async throws { try await work { try await $0.back() }; await refreshView() }
    func forward() async throws { try await work { try await $0.forward() }; await refreshView() }
    func reload() async throws { try await work { try await $0.reload() }; await refreshView() }

    func scroll(by pixels: Int) async throws {
        try await work { try await $0.scroll(by: pixels) }
        await refreshView()
    }

    /// Taps the page at a position given as a fraction (0...1) of the visible page.
    func tap(xFraction: Double, yFraction: Double) async throws {
        try await work { try await $0.tap(xFraction: xFraction, yFraction: yFraction) }
        try? await Task.sleep(nanoseconds: 600_000_000)
        await refreshView()
    }

    /// Types text into the field that has the focus in the real browser.
    func type(_ text: String) async throws {
        try await work { try await $0.type(text) }
        await refreshView()
    }

    /// Reads what a website can see in the real browser.
    func signals() async throws -> [String: Any] {
        try await work { try await $0.signals() }
    }
}
