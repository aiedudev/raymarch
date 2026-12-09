import CryptoKit
import Foundation
import Security

/// Generic passwords and keys in the login keychain, readable without a prompt by this app only.
enum Keychain {
    private static func query(_ service: String, _ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func readData(service: String, account: String) -> Data? {
        var q = query(service, account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return data
    }

    static func read(service: String, account: String) -> String? {
        readData(service: service, account: account).flatMap { String(data: $0, encoding: .utf8) }
    }

    @discardableResult
    static func saveData(_ data: Data, service: String, account: String) -> Bool {
        delete(service: service, account: account)
        var q = query(service, account)
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult
    static func save(_ secret: String, service: String, account: String) -> Bool {
        saveData(Data(secret.utf8), service: service, account: account)
    }

    /// Reads an existing 256-bit key from the keychain, or creates and stores a new one.
    static func symmetricKey(service: String, account: String) -> SymmetricKey? {
        if let data = readData(service: service, account: account), data.count == 32 {
            return SymmetricKey(data: data)
        }
        let key = SymmetricKey(size: .bits256)
        let raw = key.withUnsafeBytes { Data($0) }
        guard saveData(raw, service: service, account: account) else { return nil }
        return key
    }

    static func delete(service: String, account: String) {
        SecItemDelete(query(service, account) as CFDictionary)
    }
}
