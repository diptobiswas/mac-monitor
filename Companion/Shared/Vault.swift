import Foundation
import Security
import WidgetKit

enum Vault {
    static func item(_ account: String) throws -> [String: Any] {
        guard let bundle = Bundle.main.bundleIdentifier,
              let group = Bundle.main.object(forInfoDictionaryKey: "KeychainGroup") as? String,
              !group.contains("$") else { throw LinkError.storage }
        let isWidget = Bundle.main.bundleURL.pathExtension == "appex"
        let appID = isWidget ? String(bundle.dropLast(".widget".count)) : bundle
        guard !appID.isEmpty, (!isWidget || bundle == appID + ".widget"),
              group.hasSuffix("." + appID) else { throw LinkError.storage }
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrAccessGroup as String: group,
                kSecAttrService as String: appID,
                kSecAttrAccount as String: account,
                kSecAttrSynchronizable as String: false]
    }

    static func load<T: Decodable>(_ name: String, as type: T.Type) throws -> T? {
        var query = try item(name)
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw LinkError.storage }
        return try JSONDecoder().decode(T.self, from: data)
    }

    static func save<T: Encodable>(_ name: String, _ value: T) throws {
        let query = try item(name)
        let payload = try JSONEncoder().encode(value)
        var record = query
        record[kSecValueData as String] = payload
        record[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(record as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let update = [kSecValueData as String: payload]
            guard SecItemUpdate(query as CFDictionary, update as CFDictionary) == errSecSuccess else { throw LinkError.storage }
        } else if status != errSecSuccess { throw LinkError.storage }
    }

    static var latest: Reading? { try? load("last-v2", as: Reading.self) }
    static func remember(_ value: Reading) throws {
        if let latest, latest.date >= value.date { return }
        try save("last-v2", value)
    }
}
