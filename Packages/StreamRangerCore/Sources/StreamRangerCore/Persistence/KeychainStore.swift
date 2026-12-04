import Foundation
import Security

public protocol SecretStoreProtocol: Sendable {
    func saveSecret(_ value: String, forKey key: String) throws
    func loadSecret(forKey key: String) throws -> String?
    func deleteSecret(forKey key: String) throws
}

public enum SecretStoreError: Error, LocalizedError, Sendable {
    case encodingFailed
    case osStatus(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .encodingFailed: return "Unable to encode secret value as UTF-8."
        case .osStatus(let status): return "Keychain operation failed with status \(status)."
        }
    }
}

public struct KeychainSecretStore: SecretStoreProtocol {
    public let service: String

    public init(service: String = "com.streamranger.secrets") {
        self.service = service
    }

    public func saveSecret(_ value: String, forKey key: String) throws {
        guard let data = value.data(using: .utf8) else {
            throw SecretStoreError.encodingFailed
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]

        let attributes: [String: Any] = [
            kSecValueData as String: data
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw SecretStoreError.osStatus(addStatus)
            }
        } else if updateStatus != errSecSuccess {
            throw SecretStoreError.osStatus(updateStatus)
        }
    }

    public func loadSecret(forKey key: String) throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw SecretStoreError.osStatus(status)
        }
        guard let data = result as? Data, let string = String(data: data, encoding: .utf8) else {
            return nil
        }
        return string
    }

    public func deleteSecret(forKey key: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SecretStoreError.osStatus(status)
        }
    }
}

public final class InMemorySecretStore: SecretStoreProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: String] = [:]

    public init() {}

    public func saveSecret(_ value: String, forKey key: String) throws {
        lock.withLock { storage[key] = value }
    }

    public func loadSecret(forKey key: String) throws -> String? {
        lock.withLock { storage[key] }
    }

    public func deleteSecret(forKey key: String) throws {
        _ = lock.withLock { storage.removeValue(forKey: key) }
    }
}

/// Plain local application storage for stream keys (`~/Library/Application Support/StreamRanger/stream_keys.json`),
/// avoiding macOS Keychain prompts during local builds and daily studio use.
public final class AppStorageSecretStore: SecretStoreProtocol, @unchecked Sendable {
    private let fileURL: URL
    private let lock = NSLock()

    public init(directoryURL: URL? = nil) {
        let baseDir: URL
        if let directoryURL {
            baseDir = directoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            baseDir = appSupport.appendingPathComponent("StreamRanger", isDirectory: true)
        }
        self.fileURL = baseDir.appendingPathComponent("stream_keys.json")
    }

    public func saveSecret(_ value: String, forKey key: String) throws {
        try lock.withLock {
            var dict = loadDictionaryUnlocked()
            dict[key] = value
            try saveDictionaryUnlocked(dict)
        }
    }

    public func loadSecret(forKey key: String) throws -> String? {
        lock.withLock {
            loadDictionaryUnlocked()[key]
        }
    }

    public func deleteSecret(forKey key: String) throws {
        try lock.withLock {
            var dict = loadDictionaryUnlocked()
            dict.removeValue(forKey: key)
            try saveDictionaryUnlocked(dict)
        }
    }

    private func loadDictionaryUnlocked() -> [String: String] {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func saveDictionaryUnlocked(_ dict: [String: String]) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(dict)
        try data.write(to: fileURL, options: [.atomic])
    }
}
