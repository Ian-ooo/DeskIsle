import Foundation
import Combine
import CoreGraphics
import DeskIsleCore

/// 分区 PIN 的**会话内**锁定状态（内存态，绝不落盘）。
///
/// 设计要点：
/// - 「当前是否锁定」不写进配置 —— 每次启动所有设了密码的分区都重新锁定，
///   这样用户忘 PIN 时不会永久看不到内容（还有系统凭据恢复兜底）。
/// - 配置里只有不可逆的 `passcodeHash`；明文 PIN 只存在系统钥匙串（见 `PasscodeRecovery`）。
/// - 失败计数 / 锁定截止时间同样只在内存 —— 重启即清零，避免「昨晚手滑 5 次今天还锁着」。
/// - ObservedObject 单例：`PartitionView` 订阅它，解锁 / 锁定后 `@Published` 触发重绘。
final class PasscodeState: ObservableObject {
    static let shared = PasscodeState()

    /// 本会话内已解锁的分区 id。设了密码但不在这里 = 内容虚化。
    @Published private(set) var unlocked: Set<String> = []
    /// 连续输错次数（仅未解锁期间累计）。
    private var failures: [String: Int] = [:]
    /// 递增锁定的解除时刻；now < 此值期间即使输对也不放行。
    private var lockUntil: [String: Date] = [:]

    /// 空闲自动锁的分钟数来源，由 AppDelegate 从配置注入（0 = 关闭）。
    var autoLockMinutes: () -> Int = { PasscodeAutoLock.defaultMinutes }
    private var tick: AnyCancellable?

    private init() {
        // 秒级巡检：空闲判据用系统级 HID 输入时间（见 idleSeconds），不需要辅助功能权限，
        // 也不会把「用户正在别的 app 打字」误判成 DeskIsle 无人使用。
        tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.checkIdleAutoLock() }
    }

    /// 整机最后一次键鼠输入距今秒数。`.any` = kCGEventAny(-1)，Swift 没有对应符号常量。
    private func idleSeconds() -> Double {
        let any = CGEventType(rawValue: UInt32(bitPattern: -1))!
        return CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: any)
    }

    private func checkIdleAutoLock() {
        guard !unlocked.isEmpty else { return }
        let minutes = autoLockMinutes()
        guard PasscodeAutoLock.shouldLock(idleSeconds: idleSeconds(), minutes: minutes) else { return }
        lockAll()
    }

    /// 系统锁屏 / 睡眠：无条件重新遮挡所有已解锁分区。
    func lockAll() {
        guard !unlocked.isEmpty else { return }
        unlocked.removeAll()
        failures.removeAll()
        lockUntil.removeAll()
    }

    /// 是否有密码保护（配置里存在合法哈希）。
    func isProtected(_ id: String, config: Config) -> Bool {
        guard let s = config.str("passcodeHash", of: id), !s.isEmpty else { return false }
        return PasscodeHash.parse(s) != nil
    }

    /// 分区当前是否处于「密码遮挡」态。
    func isLocked(_ id: String, config: Config) -> Bool {
        isProtected(id, config: config) && !unlocked.contains(id)
    }

    enum VerifyResult {
        case ok
        case wrongPin
        case locked(remainingSeconds: Int)
        case noPassword
    }

    /// 校验 PIN。成功则标记解锁并清空失败计数；失败按 `PasscodeHash.lockSeconds` 递增锁定。
    @discardableResult
    func verify(_ pin: String, for id: String, config: Config) -> VerifyResult {
        guard let stored = config.str("passcodeHash", of: id),
              PasscodeHash.parse(stored) != nil else { return .noPassword }

        if let until = lockUntil[id], Date() < until {
            return .locked(remainingSeconds: max(1, Int(ceil(until.timeIntervalSinceNow))))
        }

        guard PasscodeHash.isValidPin(pin), PasscodeHash.verify(pin: pin, stored: stored) else {
            let n = (failures[id] ?? 0) + 1
            failures[id] = n
            let secs = PasscodeHash.lockSeconds(afterFailures: n)
            if secs > 0 { lockUntil[id] = Date().addingTimeInterval(TimeInterval(secs)) }
            return .wrongPin
        }

        unlocked.insert(id)
        failures[id] = nil
        lockUntil[id] = nil
        return .ok
    }

    /// 解锁失败剩余秒数（0 = 未被锁定）。供 UI 显示倒计时。
    func lockedSeconds(_ id: String) -> Int {
        guard let until = lockUntil[id], Date() < until else { return 0 }
        return max(1, Int(ceil(until.timeIntervalSinceNow)))
    }

    func lock(id: String) {
        unlocked.remove(id)
        failures[id] = nil
        lockUntil[id] = nil
    }

    /// 设置 / 改密码成功后调用：**立即重新遮挡**。
    /// 用户的需求是「设完密码内容就虚化」，不能为了省一次输入而把刚设完的分区留在解锁态 ——
    /// 那看起来就像密码功能没生效。本机恢复记录只用于「忘记密码」时确认身份并重设。
    func lockAfterSet(_ id: String) {
        lock(id: id)
    }

    /// 移除密码后调用：清掉解锁态与失败态。
    func forget(_ id: String) {
        unlocked.remove(id)
        failures[id] = nil
        lockUntil[id] = nil
    }
}
