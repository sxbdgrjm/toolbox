import Foundation
import Security

/// 最小 Keychain 封装：AI 的 API Key 只存这里，不写配置文件。
/// ad-hoc 签名/无 entitlement 时 data-protection keychain 可能不可用，自动回退到默认钥匙串。
///
/// 写入不变量（R2-01）：
/// - 同一个 account 只保留一份有效值；任一路径写入成功后清掉另一把钥匙串里的旧副本。
/// - 只有在 data-protection 中**没有旧条目**（errSecItemNotFound）或该钥匙串在当前
///   签名/环境下**不可用**（errSecMissingEntitlement / errSecNotAvailable / errSecNoSuchKeychain）
///   时才回退到默认钥匙串；旧条目存在但更新失败（ACL、锁定、交互不允许等）直接失败，
///   绝不写第二份，避免出现“界面提示保存成功，读取却仍拿到旧 Key”。
enum Keychain {
    private static let service = "local.toolbox.ai"

    /// 自检/CI 禁止访问钥匙串，避免 ad-hoc 重签后弹出 ACL 授权把进程卡住。
    private static var isDisabled: Bool {
        ProcessInfo.processInfo.environment["TOOLBOX_DISABLE_KEYCHAIN"] == "1"
    }

    // MARK: - 测试钩子

    /// 仅自检/单测使用：替换系统 Keychain 的内存后端。非 nil 时优先于系统 Keychain，
    /// 且不受 `TOOLBOX_DISABLE_KEYCHAIN` 影响；正式运行路径不设置。
    /// update/add/delete 返回 Security 的 `OSStatus`（如 errSecSuccess / errSecItemNotFound /
    /// errSecMissingEntitlement / errSecInteractionNotAllowed）。
    struct TestBackend {
        var update: (_ account: String, _ data: Data, _ useDataProtection: Bool) -> OSStatus
        var add: (_ account: String, _ data: Data, _ useDataProtection: Bool) -> OSStatus
        var read: (_ account: String, _ useDataProtection: Bool) -> String?
        var delete: (_ account: String, _ useDataProtection: Bool) -> OSStatus
    }

    static var testBackend: TestBackend?

    // MARK: - 系统后端

    private struct Ops {
        let update: (_ account: String, _ data: Data, _ useDataProtection: Bool) -> OSStatus
        let add: (_ account: String, _ data: Data, _ useDataProtection: Bool) -> OSStatus
        let read: (_ account: String, _ useDataProtection: Bool) -> String?
        let delete: (_ account: String, _ useDataProtection: Bool) -> OSStatus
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

    private static func valueAttributes(_ data: Data) -> [String: Any] {
        [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
    }

    private static func operations() -> Ops? {
        if let backend = testBackend {
            return Ops(
                update: backend.update,
                add: backend.add,
                read: backend.read,
                delete: backend.delete
            )
        }
        guard !isDisabled else { return nil }
        return Ops(
            update: { account, data, useDataProtection in
                let query = Keychain.baseQuery(account: account, useDataProtection: useDataProtection)
                return SecItemUpdate(query as CFDictionary, Keychain.valueAttributes(data) as CFDictionary)
            },
            add: { account, data, useDataProtection in
                var query = Keychain.baseQuery(account: account, useDataProtection: useDataProtection)
                query.merge(Keychain.valueAttributes(data)) { _, new in new }
                return SecItemAdd(query as CFDictionary, nil)
            },
            read: { account, useDataProtection in
                var query = Keychain.baseQuery(account: account, useDataProtection: useDataProtection)
                query[kSecReturnData as String] = true
                query[kSecMatchLimit as String] = kSecMatchLimitOne
                var result: CFTypeRef?
                let status = SecItemCopyMatching(query as CFDictionary, &result)
                guard status == errSecSuccess, let data = result as? Data else { return nil }
                return String(data: data, encoding: .utf8)
            },
            delete: { account, useDataProtection in
                SecItemDelete(Keychain.baseQuery(account: account, useDataProtection: useDataProtection) as CFDictionary)
            }
        )
    }

    // MARK: - 写

    private enum StoreResult {
        case success
        /// update 返回 errSecItemNotFound（没有旧条目），随后的 add 也未能成功。
        case notFound(OSStatus)
        /// 旧条目存在但 update 失败（ACL / 锁定 / 交互不允许 / DP 不可用等）。
        case failed(OSStatus)
    }

    @discardableResult
    static func set(_ value: String, account: String) -> Bool {
        let trace = AppLog.trace(.keySet)
        defer { trace?.finish() }
        let result = setValue(value, account: account)
        trace?.success = result
        return result
    }

    private static func setValue(_ value: String, account: String) -> Bool {
        guard let ops = operations() else { return false }
        let data = Data(value.utf8)

        /// 优先原地更新：旧条目存在时失败会保留旧值；只有 update 明确 notFound 才尝试新增。
        func store(useDataProtection: Bool) -> StoreResult {
            let updateStatus = ops.update(account, data, useDataProtection)
            if updateStatus == errSecSuccess { return .success }
            guard updateStatus == errSecItemNotFound else { return .failed(updateStatus) }

            let addStatus = ops.add(account, data, useDataProtection)
            if addStatus == errSecSuccess { return .success }
            if addStatus == errSecDuplicateItem {
                // 极小概率竞态：另一个进程刚写入同一条目，再更新一次。
                let retryStatus = ops.update(account, data, useDataProtection)
                if retryStatus == errSecSuccess { return .success }
                return .failed(retryStatus)
            }
            return .notFound(addStatus)
        }

        switch store(useDataProtection: true) {
        case .success:
            // 只保留一份：清掉默认钥匙串里的旧副本，避免读取/清理时留下第二个 secret。
            _ = ops.delete(account, false)
            return true

        case .notFound:
            // data-protection 中不存在旧条目：可安全回退到默认钥匙串。
            guard case .success = store(useDataProtection: false) else { return false }
            // 回退成功后清掉 data-protection 里的任何残留；读取顺序仍先 DP。
            _ = ops.delete(account, true)
            return true

        case .failed(let status):
            // 旧条目存在但更新失败：绝不写第二份（否则读取先命中 DP 旧值）。
            guard isDataProtectionUnavailable(status) else { return false }
            // data-protection 钥匙串在当前签名/环境下不可用（如 ad-hoc 无 entitlement 时
            // SecItemUpdate 返回 errSecMissingEntitlement）：只能用默认钥匙串，
            // 此时不存在可读的 DP 旧条目，不会读到旧值。
            guard case .success = store(useDataProtection: false) else { return false }
            _ = ops.delete(account, true)
            return true
        }
    }

    /// data-protection 钥匙串在当前进程不可用的错误码；这类错误意味着 DP 中不存在可读条目。
    private static func isDataProtectionUnavailable(_ status: OSStatus) -> Bool {
        status == errSecMissingEntitlement
            || status == errSecNotAvailable
            || status == errSecNoSuchKeychain
    }

    // MARK: - 读

    static func get(account: String) -> String? {
        let trace = AppLog.trace(.keyGet)
        defer { trace?.finish() }
        let result = getValue(account: account)
        // 未配置 Key 是正常状态（本机 endpoint 或测试连接空字段），记为 missing/INFO，
        // 不能每次请求都产生一条 keychain.get 失败的错误日志。
        trace?.success = result != nil
        trace?.missing = result == nil
        return result
    }

    private static func getValue(account: String) -> String? {
        guard let ops = operations() else { return nil }
        if let value = ops.read(account, true) { return value }
        return ops.read(account, false)
    }

    // MARK: - 删

    /// 删除两把钥匙串中的同名条目。只有两边都是 success / notFound
    /// （data-protection 不可用也算“没有可删条目”）才返回 true。
    @discardableResult
    static func delete(account: String) -> Bool {
        let trace = AppLog.trace(.keyDelete)
        defer { trace?.finish() }
        let result = deleteValue(account: account)
        trace?.success = result
        return result
    }

    private static func deleteValue(account: String) -> Bool {
        guard let ops = operations() else { return true }
        let dpStatus = ops.delete(account, true)
        let defaultStatus = ops.delete(account, false)
        let dpOK = isDeleteSuccess(dpStatus) || isDataProtectionUnavailable(dpStatus)
        let defaultOK = isDeleteSuccess(defaultStatus)
        return dpOK && defaultOK
    }

    private static func isDeleteSuccess(_ status: OSStatus) -> Bool {
        status == errSecSuccess || status == errSecItemNotFound
    }
}
