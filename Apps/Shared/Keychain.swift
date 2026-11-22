import Foundation
import Security

/// 最小 Keychain 封装：AI 的 API Key 只存这里，不写配置文件。
/// ad-hoc 签名/无 entitlement 时 data-protection keychain 可能不可用，自动回退到默认钥匙串。
enum Keychain {
    private static let service = "local.toolbox.ai"

    /// 自检/CI 禁止访问钥匙串，避免 ad-hoc 重签后弹出 ACL 授权把进程卡住。
    private static var isDisabled: Bool {
        ProcessInfo.processInfo.environment["TOOLBOX_DISABLE_KEYCHAIN"] == "1"
    }

    private static func baseQuery(account: String, useDataProtection: Bool) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if useDataProtection {
            query[kSecUseDataProtectionKeychain as String] = true
        }
        return query
    }

    @discardableResult
    static func set(_ value: String, account: String) -> Bool {
        guard !isDisabled else { return false }
        let data = Data(value.utf8)
        if store(data, account: account, useDataProtection: true) { return true }
        return store(data, account: account, useDataProtection: false)
    }

    private static func store(_ data: Data, account: String, useDataProtection: Bool) -> Bool {
        let query = baseQuery(account: account, useDataProtection: useDataProtection)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]

        // 优先原地更新：失败时旧 Key 保持不变，避免“换 Key 失败把旧 Key 弄丢”
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        guard updateStatus == errSecItemNotFound else { return false }

        var addQuery = query
        addQuery.merge(attributes) { _, new in new }
        return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
    }

    static func get(account: String) -> String? {
        guard !isDisabled else { return nil }
        if let value = read(account: account, useDataProtection: true) { return value }
        return read(account: account, useDataProtection: false)
    }

    private static func read(account: String, useDataProtection: Bool) -> String? {
        var query = baseQuery(account: account, useDataProtection: useDataProtection)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(account: String) {
        guard !isDisabled else { return }
        SecItemDelete(baseQuery(account: account, useDataProtection: true) as CFDictionary)
        SecItemDelete(baseQuery(account: account, useDataProtection: false) as CFDictionary)
    }
}
