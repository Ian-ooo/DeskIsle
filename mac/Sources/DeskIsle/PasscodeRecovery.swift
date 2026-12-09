import Foundation
import Security

/// 分区 PIN 的**本机恢复令牌**存储（mac Keychain / Windows DPAPI）。
///
/// 用途只有一个：用户忘 PIN 时点「忘记密码」，用这里的本机记录确认身份后重设 PIN。
/// - 只存本机系统钥匙串，**不写配置文件、不跨端同步** —— 恢复本来就是本机账户级操作。
/// - 用 `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`：锁屏 / 备份到新机都取不出来。
/// - 这是「隐私遮挡」而非加密产品：PIN 只挡随手窥屏，钥匙串里的令牌也只是 convenience。
/// - 设置密码时写入，改密码时覆盖，移除密码时删除。
enum PasscodeRecovery {
    private static let service = "deskisle.partition.pin"

    static func store(_ pin: String, for partitionID: String) {
        guard let data = pin.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: partitionID,
        ]
        // SecItemAdd 在已存在时返回 errSecDuplicateItem → 先删再存（覆盖语义）。
        SecItemDelete(query as CFDictionary)
        let add: [String: Any] = query.merging([
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]) { _, new in new }
        SecItemAdd(add as CFDictionary, nil)
    }

    static func load(for partitionID: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: partitionID,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func remove(for partitionID: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: partitionID,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
