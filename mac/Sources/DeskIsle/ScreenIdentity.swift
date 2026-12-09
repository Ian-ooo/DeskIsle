import AppKit
import CoreGraphics
import DeskIsleCore

/// 显示器的**稳定身份**。
///
/// ## 为什么需要它（改之前请先读完）
/// `CGDirectDisplayID`（即 `NSScreen.displayID`）是系统**每次开机重新分配**的数字。
/// 一旦把它当持久标识写进配置，两次开机之间它可能指向另一块屏 —— 或者干脆不存在：
/// 1. 分区按 `screenId` 找回自己的屏 → 找到的是**另一块**（或找不到，回退到主屏）；
/// 2. 布局套到尺寸不同的屏上 → 位置被挤、随后的「自适应」按那块屏重算宽高；
/// 3. 用户看到的是「重启后分区换了屏、还变窄变矮」。
/// 实测现场：`69734406` 关机前是 1920 外接屏，重启后成了 1680 内置屏。
///
/// 稳定身份来自 EDID（厂商 + 产品号 + 序列号）派生的 UUID：
/// `CGDisplayCreateUUIDFromDisplayID`。同一块屏换接口、插拔、重启都不变。
///
/// ## 稳定性等级（写进配置的键都带前缀，一眼能看出可靠度）
/// - `uuid:…` —— 硬件派生，**重启/插拔不变**。正常情况都是这个。
/// - `dev:…`  —— 拿不到硬件 UUID 时的兜底（个别虚拟屏 / 无线投屏），等价于旧行为，会漂。
///
/// ⚠️ 只在主线程使用（AppKit 的屏幕枚举本身也只在主线程可靠）。
/// 缓存必须在 `didChangeScreenParameters` 时清掉：ID 会被**复用**给另一块屏，
/// 不清缓存就会把新屏当旧屏。
enum ScreenIdentity {

    /// 硬件 UUID 派生的稳定键前缀。
    static let uuidPrefix = "uuid:"
    /// 兜底键前缀：不稳定，仅用于「没有更好选择」时避免崩溃。
    static let devicePrefix = "dev:"

    private static var cache: [CGDirectDisplayID: String] = [:]

    /// 屏幕集合可能变了（插拔 / 唤醒 / 分辨率切换）→ 作废缓存。
    static func invalidateCache() { cache.removeAll() }

    /// 指定运行时 ID 的稳定键。
    static func stableKey(forDisplayID displayID: CGDirectDisplayID) -> String {
        if let hit = cache[displayID] { return hit }
        var key: String
        if let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() {
            key = uuidPrefix + (CFUUIDCreateString(nil, uuid) as String)
        } else {
            // 拿不到 EDID 派生的 UUID：只能退回运行时 ID。它照样会漂，
            // 但比「配置里没有归属」强 —— 至少同一次开机内是对的。
            key = devicePrefix + String(displayID)
        }
        cache[displayID] = key
        return key
    }

    /// 一块屏的迁移判据数据（稳定键 + 几何）。
    static func geometry(for screen: NSScreen) -> ScreenGeometry {
        let id = screen.displayID
        return ScreenGeometry(key: stableKey(forDisplayID: id),
                              displayID: id,
                              width: Double(screen.frame.width),
                              height: Double(screen.frame.height),
                              // 内置屏尺寸固定，「布局漂移」几乎总是发生在外接屏上 —— 判据里要用到
                              isBuiltin: CGDisplayIsBuiltin(id) != 0)
    }

    /// 按稳定键找回**当前有效**的 `NSScreen`。
    /// 屏不在线（拔掉 / 还在握手）时返回 nil —— 调用方此时应「保留归属、等待」，而不是改挂到别的屏。
    static func screen(forKey key: String) -> NSScreen? {
        guard !key.isEmpty else { return nil }
        return NSScreen.screens.first { self.stableKey(forDisplayID: $0.displayID) == key }
    }

    /// 按稳定键取当前运行时 ID。
    static func displayID(forKey key: String) -> CGDirectDisplayID? {
        screen(forKey: key)?.displayID
    }
}
