import Foundation
import UIKit

/// One device's linked Android phone (real phone or emulator, on your computer), as the app shows it.
/// It runs a `PhoneSession` (PhoneControl.swift). Every picture, app name and text comes from the phone.
@MainActor
final class PhoneController: ObservableObject {
    enum State: String { case off = "Off", connecting = "Connecting", connected = "Connected", failed = "Failed" }

    @Published private(set) var state: State = .off
    @Published private(set) var screenshot: UIImage?
    @Published private(set) var currentApp = ""
    @Published private(set) var lastError: String?
    @Published private(set) var busy = false
    /// What the phone reports about itself, as readable lines.
    @Published private(set) var infoLines: [(String, String)] = []
    @Published private(set) var applied: [String] = []
    @Published private(set) var notApplied: [String] = []

    private var session: PhoneSession?
    private var connectedLink: PhoneLink?
    private var generation = 0
    private(set) var sessionEnded = false

    var isConnected: Bool { state == .connected }
    /// Where the open phone session runs (no user name or key), so it can be closed after a restart.
    var sessionRecord: OpenRealSession? {
        guard let id = session?.sessionID, let hub = connectedLink?.appiumURL else { return nil }
        return OpenRealSession(hubURL: hub, sessionID: id)
    }
    var summary: String {
        let phone = infoLines.first { $0.0 == "Phone" }?.1 ?? "Android phone"
        let android = infoLines.first { $0.0 == "Android" }?.1
        return android.map { "\(phone), Android \($0)" } ?? phone
    }

    func connect(config: EnvironmentConfig) async throws {
        guard let link = config.phone, link.isValid else {
            throw LabError("Device \(config.id) has no Android phone set up. Add one in the device settings.")
        }
        if isConnected && connectedLink == link { return }
        if state == .connecting { throw LabError("The phone of device \(config.id) is already connecting. Wait a moment.", recoverable: true) }
        await disconnect()
        state = .connecting
        lastError = nil
        sessionEnded = false
        generation += 1
        let mine = generation
        do {
            let started = try await PhoneSession.start(config: config)
            guard mine == generation else {
                await started.end()
                throw LabError("The phone connection was stopped while it was starting.", recoverable: true)
            }
            session = started
            connectedLink = link
            infoLines = started.infoLines
            applied = started.applied
            notApplied = started.notApplied
            state = .connected
            await refreshView()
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
        connectedLink = nil
        sessionEnded = false
        screenshot = nil
        currentApp = ""
        infoLines = []; applied = []; notApplied = []
        state = .off
        if let old { await old.end() }
    }

    private func work<T>(refresh: Bool = true, _ body: (PhoneSession) async throws -> T) async throws -> T {
        guard let session, isConnected else { throw LabError("The phone is not connected. Connect it first.") }
        busy = true
        defer { busy = false }
        do {
            let value = try await body(session)
            lastError = nil
            if refresh {
                try? await Task.sleep(nanoseconds: 600_000_000) // let the phone draw the result
                await refreshView()
            }
            return value
        } catch {
            lastError = error.localizedDescription
            if Self.sessionIsGone(error), self.session === session {
                self.session = nil
                connectedLink = nil
                sessionEnded = true
                state = .failed
                lastError = "The phone's session has ended (Appium stopped, the phone was unplugged, or it was idle too long). Connect again."
                await session.end()
                throw LabError(lastError ?? "", recoverable: true)
            }
            throw error
        }
    }

    private static func sessionIsGone(_ error: Error) -> Bool {
        let text = error.localizedDescription.lowercased()
        return ["invalid session id", "no such session", "session deleted", "session not found", "session timed out",
                "instrumentation process is not running", "device offline", "did not answer"].contains { text.contains($0) }
    }

    /// A fresh picture of the phone screen and the app in front.
    func refreshView() async {
        guard let session, isConnected else { return }
        if let data = try? await session.screenshotPNG(), let image = UIImage(data: data), self.session === session { screenshot = image }
        if let app = try? await session.currentApp(), self.session === session { currentApp = app }
    }

    func screenshotPNG() async throws -> Data {
        let data = try await work(refresh: false) { try await $0.screenshotPNG() }
        if let image = UIImage(data: data) { screenshot = image }
        return data
    }

    func tap(xFraction: Double, yFraction: Double) async throws {
        try await work { try await $0.tap(xFraction: xFraction, yFraction: yFraction) }
    }
    @discardableResult
    func tap(text: String) async throws -> PhoneElement {
        try await work { try await $0.tap(text: text) }
    }
    func swipe(_ direction: PhoneSession.Direction) async throws {
        try await work { try await $0.swipe(direction) }
    }
    func type(_ text: String) async throws {
        try await work { try await $0.type(text) }
    }
    func press(_ key: PhoneSession.Key) async throws {
        try await work { try await $0.press(key) }
    }
    func openApp(_ package: String) async throws {
        try await work {
            try await $0.openApp(package)
            try? await Task.sleep(nanoseconds: 1_200_000_000)
        }
    }
    func closeApp(_ package: String) async throws {
        try await work { try await $0.closeApp(package) }
    }
    func openLink(_ url: URL) async throws {
        try await work {
            try await $0.openLink(url)
            try? await Task.sleep(nanoseconds: 1_500_000_000)
        }
    }
    func elements() async throws -> [PhoneElement] {
        try await work(refresh: false) { try await $0.elements() }
    }
    func setLocation(latitude: Double, longitude: Double) async throws {
        try await work(refresh: false) { try await $0.setLocation(latitude: latitude, longitude: longitude) }
    }
    /// Physical phone or emulator (nil while not connected).
    var executionKind: ExecutionKind? { isConnected ? session?.executionKind : nil }
    /// The app in front right now, asked fresh from the phone.
    func appInFront() async throws -> String {
        let app = try await work(refresh: false) { try await $0.currentApp() }
        currentApp = app
        return app
    }
    func isInstalled(_ package: String) async throws -> Bool {
        try await work(refresh: false) { try await $0.isInstalled(package) }
    }
}
