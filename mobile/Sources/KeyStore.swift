import Foundation
import Security

enum KeyStore {
    enum Problem: LocalizedError {
        case invalid, duplicate, keychain
        var errorDescription: String? {
            switch self {
            case .invalid: return "Choose an OpenSSH or PEM private key file up to 128 KB."
            case .duplicate: return "That key name already exists. Choose another name."
            case .keychain: return "Keychain unavailable. Unlock the device or import the key for this session."
            }
        }
    }
    static func readFile(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let maxSize = 128 * 1024
        let attrs = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard attrs.isRegularFile == true, (attrs.fileSize ?? 0) <= maxSize else { throw Problem.invalid }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: maxSize + 1), data.count <= maxSize,
              data.starts(with: "-----BEGIN ".utf8), data.range(of: Data("PRIVATE KEY-----".utf8)) != nil
        else { throw Problem.invalid }
        return data
    }

    private static func query(_ name: String? = nil) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: "dev.kaku.mobile.ssh.key.v1"]
        if let name { q[kSecAttrAccount as String] = name }
        return q
    }
    static func names() -> [String] {
        var q = query()
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[String: Any]] else { return [] }
        return items.compactMap { $0[kSecAttrAccount as String] as? String }.sorted()
    }
    static func fetch(_ name: String) throws -> Data {
        var q = query(name)
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let bytes = result as? Data else { throw Problem.keychain }
        return bytes
    }
    static func save(_ bytes: Data, as name: String) throws {
        var q = query(name)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        q[kSecValueData as String] = bytes
        let result = SecItemAdd(q as CFDictionary, nil)
        if result == errSecDuplicateItem { throw Problem.duplicate }
        guard result == errSecSuccess else { throw Problem.keychain }
    }
    static func delete(_ name: String) throws {
        guard SecItemDelete(query(name) as CFDictionary) == errSecSuccess else { throw Problem.keychain }
    }
}
