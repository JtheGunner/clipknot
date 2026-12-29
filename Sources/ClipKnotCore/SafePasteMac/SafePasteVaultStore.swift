import Foundation
import Security

/// Where the secrets behind the placeholders stay between two runs.
public protocol SafePasteVaultStore: Sendable {
    /// Nil when nothing was stored.
    func load() throws -> SafePasteVault?
    /// An empty vault removes what is stored.
    func save(_ vault: SafePasteVault) throws
}

/// For a sandbox run and for tests: nothing outlives the process.
public final class InMemorySafePasteVaultStore: SafePasteVaultStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: SafePasteVault?

    public init(_ vault: SafePasteVault? = nil) {
        stored = vault
    }

    public func load() throws -> SafePasteVault? { lock.withLock { stored } }

    public func save(_ vault: SafePasteVault) throws {
        lock.withLock { stored = vault.isEmpty ? nil : vault }
    }
}

/// Keeps the vault in one generic password item of its own, apart from the parked secrets, so
/// that "forget all" removes it whole.
public final class KeychainSafePasteVaultStore: SafePasteVaultStore, @unchecked Sendable {
    public static let defaultService = AppInfo.bundleIdentifier + ".safe-paste"
    private static let account = "vault"

    private let service: String
    private let lock = NSLock()
    /// After a refused read the item is left alone: writing would destroy what it holds.
    private var isLocked = false

    public init(service: String = defaultService) {
        self.service = service
    }

    public func load() throws -> SafePasteVault? {
        try lock.withLock {
            var query = item
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            isLocked = status != errSecSuccess && status != errSecItemNotFound
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess else { throw SecretVaultError.keychain(status) }
            guard let data = result as? Data,
                let vault = try? JSONDecoder().decode(SafePasteVault.self, from: data)
            else { throw SecretVaultError.corruptValue }
            return vault
        }
    }

    public func save(_ vault: SafePasteVault) throws {
        try lock.withLock {
            if vault.isEmpty {
                let status = SecItemDelete(item as CFDictionary)
                guard status == errSecSuccess || status == errSecItemNotFound else {
                    throw SecretVaultError.keychain(status)
                }
                isLocked = false
                return
            }
            guard !isLocked else { throw SecretVaultError.keychain(errSecInteractionNotAllowed) }
            let data = try JSONEncoder().encode(vault)
            let change = [kSecValueData as String: data]
            var status = SecItemUpdate(item as CFDictionary, change as CFDictionary)
            if status == errSecItemNotFound {
                var attributes = item
                attributes[kSecValueData as String] = data
                status = SecItemAdd(attributes as CFDictionary, nil)
            }
            guard status == errSecSuccess else { throw SecretVaultError.keychain(status) }
        }
    }

    private var item: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: Self.account,
        ]
    }
}
