import Foundation
import CommonCrypto

/// 分区 PIN 的加盐 PBKDF2-HMAC-SHA256 纯逻辑（mac 基线）。
///
/// 这是**隐私遮挡**不是安全加密：PIN 只有 4 位（1 万种组合），
/// 用途是挡住旁人随手窥屏，挡不住有决心的攻击者。因此：
/// - 绝不落明文，只存带盐哈希 `v1$iterations$saltHex$hashHex`；
/// - 必须配错误次数递增锁定（见 `lockSeconds`），否则 PIN 形同虚设；
/// - UI / 文档一律不出现「加密」「安全保护」字样。
///
/// 两端（mac `CryptoKit` / Windows `Rfc2898DeriveBytes`）用**同一套常量与口径**，
/// 配置可互导后仍能解锁。`derive` 与 `lockSeconds` 都进 crosscheck 对拍。
public enum PasscodeHash {
    public static let version = "v1"
    /// 迭代次数。两端 + Python 对拍脚本共用；改这里三处必须同改。
    public static let iterations = 100_000
    public static let saltByteCount = 16
    public static let hashByteCount = 32
    /// 触发递增锁定的连续失败次数门槛。
    public static let lockThreshold = 5

    public static func isValidPin(_ pin: String) -> Bool {
        pin.utf8.count == 4 && pin.utf8.allSatisfy { $0 >= 48 && $0 <= 57 }
    }

    /// 纯 KDF：给定 pin / salt / iterations 返回 32 字节 hash。
    /// 两端与 Python `hashlib.pbkdf2_hmac` 对同一输入必须逐字节相同。
    ///
    /// ⚠️ CryptoKit 没有暴露 PBKDF2，用 CommonCrypto 的原生实现（C 层，毫秒级）。
    /// 曾在 Swift 层用 `HMAC<SHA256>` 手写，10 万次迭代要 3.5 秒/次，
    /// 用户每输一次 PIN 卡 3 秒——不可接受。算法本身是标准 PBKDF2-HMAC-SHA256，
    /// 与 Python `hashlib.pbkdf2_hmac` / .NET `Rfc2898DeriveBytes` 完全等价。
    public static func derive(pin: String, salt: [UInt8], iterations: Int) -> [UInt8] {
        var derived = [UInt8](repeating: 0, count: hashByteCount)
        let status = pin.utf8CString.withUnsafeBufferPointer { pwd in
            CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2),
                pwd.baseAddress, pwd.count - 1,  // 去掉结尾 \0
                salt, salt.count,
                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                UInt32(iterations),
                &derived, derived.count)
        }
        precondition(status == errSecSuccess, "CCKeyDerivationPBKDF 失败: \(status)")
        return derived
    }

    /// 生成存储串 `v1$iterations$saltHex$hashHex`。
    /// salt 由调用方生成（随机源不进纯逻辑层，便于对拍确定性复现）。
    public static func encode(pin: String, salt: [UInt8], iterations: Int = iterations) -> String {
        let hash = derive(pin: pin, salt: salt, iterations: iterations)
        return "\(version)$\(iterations)$\(Self.hex(salt))$" + Self.hex(hash)
    }

    /// 恒定时间比较，避免按字节早退泄露前缀长度（PIN 很短，聊胜于无）。
    public static func verify(pin: String, stored: String) -> Bool {
        guard let p = parse(stored) else { return false }
        let got = derive(pin: pin, salt: p.salt, iterations: p.iterations)
        guard got.count == p.hash.count else { return false }
        var diff = UInt8(0)
        for i in got.indices { diff |= got[i] ^ p.hash[i] }
        return diff == 0
    }

    public struct Parsed {
        public let iterations: Int
        public let salt: [UInt8]
        public let hash: [UInt8]
    }

    public static func parse(_ s: String) -> Parsed? {
        let parts = s.split(separator: "$", omittingEmptySubsequences: false)
        guard parts.count == 4, parts[0] == version,
              let it = Int(parts[1]), it > 0, it <= 1_000_000,
              let salt = bytes(fromHex: String(parts[2])), salt.count == saltByteCount,
              let hash = bytes(fromHex: String(parts[3])), hash.count == hashByteCount
        else { return nil }
        return Parsed(iterations: it, salt: salt, hash: hash)
    }

    /// 连续失败 `n` 次后的锁定秒数：前 `lockThreshold` 次仍可试（0），
    /// 第 5 次起 30s，之后翻倍，封顶 3600s。整数运算，避免两端浮点差异。
    public static func lockSeconds(afterFailures n: Int) -> Int {
        guard n >= lockThreshold else { return 0 }
        var s = 30
        for _ in 5..<n { s = min(s * 2, 3600) }
        return s
    }

    // MARK: - hex

    private static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func bytes(fromHex s: String) -> [UInt8]? {
        guard s.utf8.count % 2 == 0 else { return nil }
        var out: [UInt8] = []
        var it = s.utf8.makeIterator()
        while let hi = it.next(), let lo = it.next() {
            guard let h = digit(hi), let l = digit(lo) else { return nil }
            out.append(h * 16 + l)
        }
        return out
    }

    private static func digit(_ c: UInt8) -> UInt8? {
        switch c {
        case 48...57: return c - 48
        case 97...102: return c - 97 + 10
        case 65...70: return c - 65 + 10
        default: return nil
        }
    }
}
