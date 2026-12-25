import Foundation
import Security
import Testing

@testable import ClipKnotCore

@Suite struct KeychainDatabaseKeyStoreTests {
    @Test func createsThenReturnsTheSameKey() throws {
        let store = KeychainDatabaseKeyStore(
            service: "li.wuermli.clipknot.tests.\(UUID().uuidString)", account: "test-key")
        defer { try? store.delete() }

        let first = try store.loadOrCreateKey()
        let second = try store.loadOrCreateKey()

        #expect(first.count == 32)
        #expect(first == second)
    }

    @Test func loadExistingKeyNeverCreatesOne() throws {
        let store = KeychainDatabaseKeyStore(
            service: "li.wuermli.clipknot.tests.\(UUID().uuidString)", account: "test-key")
        defer { try? store.delete() }

        #expect(throws: KeyStoreError.missingKey) { try store.loadExistingKey() }
        // Nothing was stored by the failed lookup.
        #expect(throws: KeyStoreError.missingKey) { try store.loadExistingKey() }

        let created = try store.loadOrCreateKey()
        #expect(try store.loadExistingKey() == created)
    }

    @Test func differentServicesGetDifferentKeys() throws {
        let storeA = KeychainDatabaseKeyStore(
            service: "li.wuermli.clipknot.tests.\(UUID().uuidString)", account: "k")
        let storeB = KeychainDatabaseKeyStore(
            service: "li.wuermli.clipknot.tests.\(UUID().uuidString)", account: "k")
        defer {
            try? storeA.delete()
            try? storeB.delete()
        }

        #expect(try storeA.loadOrCreateKey() != storeB.loadOrCreateKey())
    }

    /// The documented protection rests on this: macOS drops the accessibility class of an item in
    /// the login keychain, whatever its value. If this fails, macOS has started to honour it, and
    /// a binding to the Mac may have become possible. Uses an item of its own, never the real key.
    @Test(arguments: [
        kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String,
        kSecAttrAccessibleAfterFirstUnlock as String,
        "not-an-accessibility-class",
    ])
    func theLoginKeychainDropsTheAccessibilityClass(accessibility: String) throws {
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "li.wuermli.clipknot.tests.\(UUID().uuidString)",
            kSecAttrAccount as String: "test-key",
        ]
        defer { SecItemDelete(item as CFDictionary) }
        var added = item
        added[kSecValueData as String] = Data("test".utf8)
        added[kSecAttrAccessible as String] = accessibility
        #expect(SecItemAdd(added as CFDictionary, nil) == errSecSuccess)

        var query = item
        query[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        #expect(SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess)
        let stored = try #require(result as? [String: Any])
        #expect(stored[kSecAttrAccount as String] as? String == "test-key")
        #expect(stored[kSecAttrAccessible as String] == nil)
    }
}
