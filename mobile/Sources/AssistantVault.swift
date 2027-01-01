import Foundation
import Security

// Keep provider credentials separate from SSH identities. A different API
// path, host or scheme must never receive the previous endpoint's token.
enum AssistantVault {
    private static func query(_ scope: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "dev.kaku.mobile.assistant.v1",
         kSecAttrAccount as String: scope]
    }

    static func token(_ scope: String) throws -> String? {
        var q = query(scope)
        q[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = value as? Data, let text = String(data: bytes, encoding: .utf8) else {
            throw AssistantError("Could not read the API key. Unlock this device and try again.")
        }
        return text
    }

    static func save(_ value: String, scope: String) throws {
        let attributes: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let q = query(scope)
        var status = SecItemUpdate(q as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(q.merging(attributes) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw AssistantError("Could not save the API key in Keychain.") }
    }

    static func remove(_ scope: String) throws {
        let result = SecItemDelete(query(scope) as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else {
            throw AssistantError("Could not remove this API key.")
        }
    }
}
