import Foundation
import Security

/// Clé Cleanvoice : elle n'est écrite nulle part ailleurs.
enum Keychain {
    private static let query: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "local.vo.app",
        kSecAttrAccount: "cleanvoice",
    ]

    static func save(_ key: String) throws {
        try delete()
        var item = query
        item[kSecValueData] = Data(key.utf8)
        try check(SecItemAdd(item as CFDictionary, nil))
    }

    static func load() -> String? {
        var request = query
        request[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    private static func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}
