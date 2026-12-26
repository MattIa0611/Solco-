import Foundation
import Security

/// Il token personale di Discogs resta nel portachiavi dell'iPhone.
enum Keychain {
    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Solco",
            kSecAttrAccount as String: "discogs-token"
        ]
    }

    static var discogsToken: String? {
        get {
            var search = query
            search[kSecReturnData as String] = true
            search[kSecMatchLimit as String] = kSecMatchLimitOne
            var item: CFTypeRef?
            guard SecItemCopyMatching(search as CFDictionary, &item) == errSecSuccess,
                  let data = item as? Data,
                  let text = String(data: data, encoding: .utf8), !text.isEmpty else { return nil }
            return text
        }
        set {
            SecItemDelete(query as CFDictionary)
            guard let text = newValue?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
            var item = query
            item[kSecValueData as String] = Data(text.utf8)
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(item as CFDictionary, nil)
        }
    }
}
