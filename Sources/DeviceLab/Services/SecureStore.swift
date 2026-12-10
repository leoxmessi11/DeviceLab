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
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DeviceLab", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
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

    private static func key() throws -> SymmetricKey {
        if let k = keyOverrideForTesting { return k }
        if let data = Keychain.get(keyAccount), data.count == 32 { return SymmetricKey(data: data) }
        let key = SymmetricKey(size: .bits256)
        try Keychain.set(key.withUnsafeBytes { Data($0) }, for: keyAccount)
        return key
    }

    static func load() -> AppData {
        guard let sealed = try? Data(contentsOf: stateFile),
              let box = try? AES.GCM.SealedBox(combined: sealed),
              let plain = try? AES.GCM.open(box, using: key()),
              let data = try? JSONDecoder.lab.decode(AppData.self, from: plain)
        else { return AppData() }
        return data
    }

    static func save(_ data: AppData) throws {
        let plain = try JSONEncoder.lab.encode(data)
        let sealed = try AES.GCM.seal(plain, using: key())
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
