import Foundation
import CryptoKit
import Security

/// Small wrapper over the iOS Keychain. Items are stored "this device only",
/// so they are never synced to iCloud or included in unencrypted backups.
enum Keychain {
    static let service = "DeviceLab"

    static func set(_ data: Data, for account: String) throws {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw LabError("Keychain write failed (\(status)).") }
    }

    static func get(_ account: String) -> Data? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }

    /// Like `get`, but tells "there is no such item" (nil) apart from "the Keychain could not be read" (throws).
    static func read(_ account: String) throws -> Data? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw LabError("The iPhone's Keychain could not be read (\(status)).") }
        return out as? Data
    }

    static func delete(_ account: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
    }
}

/// Persists `AppData` encrypted with AES-GCM (256-bit key kept in the Keychain),
/// on top of iOS Data Protection (`.completeFileProtection`).
enum SecureStore {
    private static let keyAccount = "state-encryption-key"
    static let apiKeyAccount = "anthropic-api-key"

    static var baseDirectory: URL {
        var url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DeviceLab", isDirectory: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            // Everything DeviceLab keeps stays on this iPhone: the folder is left out of iCloud and computer backups.
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        }
        return url
    }

    /// Folders made by earlier versions are also taken out of backups.
    static func excludeFromBackup() {
        var url = baseDirectory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    /// iOS keeps Keychain items when an app is deleted. On the first start after a (re)install there is
    /// no saved data yet, so a key left behind by an earlier installation is removed.
    static func cleanUpAfterReinstall() {
        let flag = "devicelab.has-run-before"
        guard !UserDefaults.standard.bool(forKey: flag) else { return }
        if keyOverrideForTesting == nil, !FileManager.default.fileExists(atPath: stateFile.path) {
            Keychain.delete(keyAccount)
            Keychain.delete(apiKeyAccount)
        }
        UserDefaults.standard.set(true, forKey: flag)
    }
    static var stateFile: URL { baseDirectory.appendingPathComponent("state.enc") }
    static var screenshotDirectory: URL { folder("Screenshots") }
    static var reportDirectory: URL { folder("Reports") }
    static var recordingDirectory: URL { folder("Recordings") }
    static var downloadDirectory: URL { folder("Downloads") }

    private static func folder(_ name: String) -> URL {
        let url = baseDirectory.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                 attributes: [.protectionKey: FileProtectionType.complete])
        return url
    }

    /// Tests only: a key to use when the test host has no Keychain access.
    static var keyOverrideForTesting: SymmetricKey?

    /// The key that protects the saved data. A Keychain that cannot be read right now is an error;
    /// it never leads to a new key (which would make the saved data unreadable for good).
    private static func key(createIfMissing: Bool) throws -> SymmetricKey {
        if let k = keyOverrideForTesting { return k }
        if let data = try Keychain.read(keyAccount), data.count == 32 { return SymmetricKey(data: data) }
        guard createIfMissing else { throw MissingKey() }
        let key = SymmetricKey(size: .bits256)
        try Keychain.set(key.withUnsafeBytes { Data($0) }, for: keyAccount)
        return key
    }

    private struct MissingKey: Error {}

    /// Set by `load()` when saved data exists but could not be read: what happened, in plain words.
    private(set) static var loadProblem: String?
    /// True when the saved data could not be unlocked for now. Nothing is written then, so the
    /// good file on disk is not replaced by empty settings.
    private(set) static var savingPaused = false

    static func load() -> AppData {
        loadProblem = nil
        savingPaused = false
        guard FileManager.default.fileExists(atPath: stateFile.path) else { return AppData() }
        let secret: SymmetricKey
        do {
            secret = try key(createIfMissing: false)
        } catch is MissingKey {
            setAside()
            loadProblem = "The saved settings of DeviceLab could not be opened, because their key is no longer on this iPhone (this happens after restoring a backup or moving to a new iPhone). DeviceLab started with fresh settings. The old file was kept, but it cannot be opened without that key."
            return AppData()
        } catch {
            // The Keychain did not answer (for example the iPhone was just restarted). Leave everything as it is.
            savingPaused = true
            loadProblem = "DeviceLab could not unlock its saved settings just now, so it is showing default settings and will not save any changes. Your saved settings are untouched. Close DeviceLab completely and open it again."
            return AppData()
        }
        do {
            let sealed = try Data(contentsOf: stateFile)
            let plain = try AES.GCM.open(try AES.GCM.SealedBox(combined: sealed), using: secret)
            return try JSONDecoder.lab.decode(AppData.self, from: plain)
        } catch {
            setAside()
            loadProblem = "The saved settings of DeviceLab could not be read (the file is damaged or was made by a different version). DeviceLab started with fresh settings. The old file was kept on this iPhone and is not overwritten."
            return AppData()
        }
    }

    /// Moves an unreadable data file out of the way instead of overwriting it.
    private static func setAside() {
        let copy = baseDirectory.appendingPathComponent("state-unreadable-\(Int(Date().timeIntervalSince1970)).enc")
        try? FileManager.default.moveItem(at: stateFile, to: copy)
    }

    static func save(_ data: AppData) throws {
        guard !savingPaused else { throw LabError("Changes are not saved until DeviceLab has been closed and opened again.") }
        let plain = try JSONEncoder.lab.encode(data)
        let sealed = try AES.GCM.seal(plain, using: key(createIfMissing: true))
        guard let combined = sealed.combined else { throw LabError("Encryption failed.") }
        try combined.write(to: stateFile, options: [.atomic, .completeFileProtection])
    }

    /// iOS Data Protection class of the app's data file, as iOS reports it.
    static var stateFileProtectionText: String {
        guard FileManager.default.fileExists(atPath: stateFile.path) else { return "No data saved yet" }
        guard let p = try? stateFile.resourceValues(forKeys: [.fileProtectionKey]).fileProtection else { return "Not reported by iOS" }
        switch p {
        case .complete: return "Complete (locked while iPhone is locked)"
        case .completeUnlessOpen: return "Complete unless open"
        case .completeUntilFirstUserAuthentication: return "Until first unlock"
        case URLFileProtection.none: return "None"
        default: return p.rawValue
        }
    }

    static func writeProtected(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    static func sizeOfDirectory(_ url: URL) -> Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
        return files.reduce(0) { total, file in
            let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue ?? 0
            return total + size
        }
    }

    static func fileCount(_ url: URL) -> Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).count
    }

    static func wipeFolder(_ url: URL) {
        for file in (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [] {
            try? FileManager.default.removeItem(at: file)
        }
    }

    static func wipeEverything() {
        savingPaused = false
        loadProblem = nil
        try? FileManager.default.removeItem(at: baseDirectory)
        Keychain.delete(keyAccount)
        Keychain.delete(apiKeyAccount)
    }
}

extension JSONEncoder {
    static var lab: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }
}

extension JSONDecoder {
    static var lab: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
