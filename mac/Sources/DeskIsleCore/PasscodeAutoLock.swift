import Foundation

/// 分区密码「自动上锁」的纯判据（两端同源，接 Windows `Services/PasscodeAutoLock.cs`）。
///
/// 口径：
/// - `minutes == 0` 表示**关闭空闲自动锁**（系统锁屏 / 睡眠仍立即锁，见两端 PasscodeState）。
/// - 空闲时长取「整机最后一次键鼠输入距今秒数」，不是单个分区的交互 —— 人还在机器前操作别的窗口时，
///   便签不该被锁掉。mac 用 `CGEventSource.secondsSinceLastEventType`、
///   Windows 用 `GetLastInputInfo`，都在各自状态机里喂给本函数。
/// - 时长只认设置面板给的 4 档（关闭 / 2 / 3 / 5 分钟，默认 2）；外部手改配置写进非法值时归一为默认值，
///   避免 UI 下拉显示空白。
public enum PasscodeAutoLock {
    public static let defaultMinutes = 2
    public static let allowedMinutes = [0, 2, 3, 5]

    public static func normalize(_ minutes: Int) -> Int {
        allowedMinutes.contains(minutes) ? minutes : defaultMinutes
    }

    public static func shouldLock(idleSeconds: Double, minutes: Int) -> Bool {
        guard minutes > 0, idleSeconds.isFinite, idleSeconds >= 0 else { return false }
        return idleSeconds >= Double(minutes) * 60
    }
}
