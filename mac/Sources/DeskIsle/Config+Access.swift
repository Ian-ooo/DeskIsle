import Foundation
import Combine
import CoreGraphics
import DeskIsleCore
import DeskIsleLayout   // LayoutEngine.normalizedAlignMode：排列模式归一化

extension Config {
    // MARK: - 访问器

    var partitions: [[String: Any]] { raw["partitions"] as? [[String: Any]] ?? [] }
    var settings: [String: Any] { raw["settings"] as? [String: Any] ?? [:] }

    /// 「顶部横向排序」的最大列数。
    ///
    /// ⚠️⚠️ `[4, 6]` 与默认 **5** 是**三端硬约束**，mac 是这里的**功能基线**：
    /// - Windows `Models/Config.cs` 的 `MaxColumns` 写明「必须与 macOS `Config.maxColumns`
    ///   / Electron **完全一致**（4~6，默认 5）。⚠️ 那里曾经是 `Clamp(x, 4, 8)`，
    ///   跨端导入同一份备份会得到两种布局。
    /// - `Tools/crosscheck/csharp-crosscheck.py` 的对拍也按此范围校验。
    ///
    /// 列数是**所有列式布局（top/left/right）的共同输入**，改这里会静默改变
    /// 跨端导入的备份在三端各自排成什么样，所以动它之前先想清楚。
    var maxColumns: Int { min(6, max(4, (settings["maxColumns"] as? Int) ?? 5)) }

    /// 分区密码空闲自动锁时长（分钟）：0 = 关闭空闲锁（锁屏/睡眠仍立即锁）。
    /// 只认关闭 / 2 / 3 / 5，外部手改的非法值（含已下线的 10）由纯函数归一为默认 2（与 Windows 同源）。
    var passcodeAutoLockMinutes: Int {
        PasscodeAutoLock.normalize((settings["passcodeAutoLockMinutes"] as? Int) ?? PasscodeAutoLock.defaultMinutes)
    }

    /// 横排列高方向 —— **只影响「顶部横向排序」（top）**：
    /// `leftToRight` = 左侧最高、向右依次递减或相等；`rightToLeft` = 右侧最高、向左依次递减或相等。
    ///
    /// 默认 `leftToRight`。读取时对未知值回退到默认，老配置无需迁移。
    var topHeightOrder: String {
        let v = (settings["topHeightOrder"] as? String) ?? "leftToRight"
        return v == "rightToLeft" ? "rightToLeft" : "leftToRight"
    }

    var partitionWidthMode: String { (settings["partitionWidthMode"] as? String) ?? "auto" }
    /// 固定宽度模式下，每个分区的目标宽度。
    ///
    /// ⚠️ 默认 **280** 是三端共享值，同一个数字还写在：
    /// `windows/.../Services/LayoutEngine.cs` 的 `DefaultPartitionWidth`、
    /// `Tools/crosscheck/csharp-crosscheck.py` 的 `DEFAULT_PARTITION_WIDTH`、
    /// 以及 Windows `Models/Config.cs` 的兜底。改任一处都要同步其余。
    ///
    /// ⚠️⚠️ 它与 `PartitionMetrics.autoColumnWidth(minimum: 200)` 里的 **200** 是两套下限：
    /// 这个 280 管「固定宽度模式」，那个 200 管「自动宽度模式的最小可读宽度」。
    /// 用户在设置面板切模式时看到的是两套规则，**不要试图把 200 也提到 280** ——
    /// 那会让窄屏上自适应算不出足够放得下标题的宽度。
    var customPartitionWidth: CGFloat { CGFloat((settings["customPartitionWidth"] as? Double) ?? Double((settings["customPartitionWidth"] as? Int) ?? 280)) }
    var defaultPartitionHeight: CGFloat {
        let val = CGFloat((settings["defaultPartitionHeight"] as? Double) ?? Double((settings["defaultPartitionHeight"] as? Int) ?? 200))
        return max(140.0, val)
    }

    /// 分区最小高度（全局）：**新建分区**的初始高度、**自适应高度**算出的高度都不会低于它。
    ///
    /// 未显式设置时**跟随 `defaultPartitionHeight`**（默认 200）：
    /// 一是老配置无需迁移、升级后行为不变，二是符合「默认与分区默认高度一致」的预期 ——
    /// 用户改「默认高度」而从未碰过这一项时，下限跟着走。
    /// 一旦用户显式设定过，就以设定值为准，不再随默认高度变化。
    /// 硬下限同样取 140（与默认高度的可输入下限一致），避免把分区压得只剩标题栏。
    var minPartitionHeight: CGFloat {
        if let d = settings["minPartitionHeight"] as? Double { return max(140.0, CGFloat(d)) }
        if let i = settings["minPartitionHeight"] as? Int { return max(140.0, CGFloat(i)) }
        return defaultPartitionHeight
    }

    /// 分区背景不透明度（全局，滑动可调）：
    /// 0 = 最通透（仅保留系统毛玻璃层），1 = 深色实底。
    /// 默认 0.10 —— 与历史上写死的遮罩值一致，老配置升级后视觉不变。
    var partitionBgOpacity: Double {
        guard let v = settings["partitionBgOpacity"] as? Double else { return 0.10 }
        return min(1.0, max(0.0, v))
    }
    var hasPinned: Bool { partitions.contains { ($0["isAlwaysOnTop"] as? Bool) == true } }

    func index(of id: String) -> Int? { partitions.firstIndex { ($0["id"] as? String) == id } }
    func partition(_ id: String) -> [String: Any]? { index(of: id).flatMap { partitions[$0] } }

    // MARK: - 布局预设

    /// 全部布局预设（跨所有显示器）。
    /// 解析失败的条目（字段缺失、手改配置改坏）静默跳过，不影响其余预设。
    var allLayoutPresets: [LayoutPreset] {
        (raw["layoutPresets"] as? [[String: Any]] ?? []).compactMap { LayoutPreset(dict: $0) }
    }

    /// 指定显示器上的布局预设，按保存时间倒序（最近存的排最前）。
    func layoutPresets(forScreen sid: CGDirectDisplayID) -> [LayoutPreset] {
        let key = stableKeyForDisplay(sid)
        return allLayoutPresets
            .filter { $0.screenKey == key || ($0.screenKey == nil && $0.screenID == sid) }
            .sorted { $0.savedAt > $1.savedAt }
    }

    // MARK: - 字段取值辅助

    static func num(_ v: Any?) -> Double {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let n = v as? NSNumber { return n.doubleValue }
        return 0
    }
    static func str(_ v: Any?) -> String? { v as? String }
    static func bool(_ v: Any?) -> Bool { (v as? Bool) ?? false }

    func num(_ key: String, of id: String) -> Double {
        guard let p = partition(id) else { return 0 }
        return Self.num(p[key])
    }
    func str(_ key: String, of id: String) -> String? {
        guard let p = partition(id) else { return nil }
        return Self.str(p[key])
    }
    func bool(_ key: String, of id: String) -> Bool {
        guard let p = partition(id) else { return false }
        return Self.bool(p[key])
    }
    func style(_ key: String, of id: String, default d: Double) -> Double {
        guard let p = partition(id), let st = p["style"] as? [String: Any], let v = st[key] else { return d }
        return Self.num(v)
    }
    func styleStr(_ key: String, of id: String, default d: String) -> String {
        guard let p = partition(id), let st = p["style"] as? [String: Any], let v = Self.str(st[key]) else { return d }
        return v
    }

    /// 分区里可写进 `style` 的样式键（其余键写在分区根层）。
    static let styleKeys: Set<String> = ["blurAmount", "borderRadius", "bgColor", "bgOpacity", "headerColor", "textColor"]

    // MARK: - 视图侧缓存（徽标计数）

    static let todoBadgeTTL: TimeInterval = 60
    static let badgeFallbackTTL: TimeInterval = 5

    /// 目录变化后立刻作废该分区的徽标缓存（由 `FolderWatcher` 回调驱动）。
    ///
    /// ⚠️ **必须连带递增 `revision`**：只清缓存是没用的 ——
    /// `badgeCount` 是在 `body` 里求值的，而 `PartitionView` 只在 `revision` 变化时
    /// 才重算 body。缓存清了却不重画，界面上的数字就永远停在旧值上。
    /// 实测症状：`work` 分区磁盘上只有 10 项，徽标一直显示 11（几分钟都不动），
    /// 一直到用户碰了什么会触发 `updateUI` 的操作才自己纠正过来。
    func invalidateBadge(_ id: String) {
        badgeCounts.removeValue(forKey: id)
        badgeCountedAt.removeValue(forKey: id)
        revision += 1
    }


    /// 整份配置被替换后作废**全部**视图侧缓存（并清掉已删分区的残留）。
    ///
    /// 必须显式调用，因为这类替换会一次性换掉全部数据：
    /// 启动加载、外部改写后的热重载、**导入配置备份**、**恢复历史快照**、删除分区。
    /// 漏掉的话界面会继续显示替换之前的旧数字（缓存键没变 → 命中旧缓存）。
    func invalidateAllViewCaches() {
        badgeCounts.removeAll()
        badgeCountedAt.removeAll()
        todoBadgeInfo.removeAll()
        todoBadgeAt.removeAll()
        badgeRefreshQueued.removeAll()
    }

    /// 把一次**已经扫完**的可见条目数写进徽标缓存。
    ///
    /// 数字没变只刷新时间戳，不递增 `revision`：目录轮询经常扫出同一份列表，
    /// 每次都让所有分区重算 body 没有意义。数字变了才重画，标题栏才会换成新数字。
    func storeBadgeCount(_ id: String, _ count: Int) {
        let previous = badgeCounts[id]
        badgeCounts[id] = count
        badgeCountedAt[id] = Date()
        badgeRefreshQueued.remove(id)
        if previous != count { revision += 1 }
    }

    /// 标题栏徽标展示模型
    struct BadgeInfo {
        let text: String
        let isAllDone: Bool
        /// 有未完成且已过期的待办。门户徽标恒为 false。
        var hasOverdue: Bool = false
    }

    /// 标题栏文件数徽标（notes 不显示）。
    ///
    /// portal 走缓存（原因见上）；todo 直接数内存里的数组，没有 IO。
    func badgeCount(of id: String) -> Int? {
        switch str("type", of: id) ?? "" {
        case "portal":
            if let cached = badgeCounts[id] {
                if let at = badgeCountedAt[id],
                   Date().timeIntervalSince(at) >= Self.badgeFallbackTTL {
                    scheduleBadgeRefresh(id)
                }
                return cached
            }
            // 还没有任何数字（分区刚出现、或整份缓存被清掉）。
            // 这一次同步数，标题栏才能在第一帧就有字；之后都走扫描写回或后台刷新。
            let n = countDirectoryEntries(of: id)
            badgeCounts[id] = n
            badgeCountedAt[id] = Date()
            return n
        case "todo":
            return todos(of: id).filter { !$0.completed }.count
        case "invoice":
            return invoices(of: id).count
        default:
            return nil
        }
    }

    /// 标题栏徽标完整展示信息（支持 todo 的「已完成/总数」及全完成标记）
    func badgeInfo(of id: String) -> BadgeInfo? {
        switch str("type", of: id) ?? "" {
        case "portal":
            if let count = badgeCount(of: id) {
                return BadgeInfo(text: "\(count)", isAllDone: false)
            }
            return nil
        case "todo":
            let now = Date()
            if let cached = todoBadgeInfo[id], let at = todoBadgeAt[id],
               now.timeIntervalSince(at) < Self.todoBadgeTTL {
                return cached
            }
            let list = todos(of: id)
            guard !list.isEmpty else {
                todoBadgeInfo.removeValue(forKey: id)
                todoBadgeAt.removeValue(forKey: id)
                return nil
            }
            let done = list.filter(\.completed).count
            let total = list.count
            let overdue = list.contains { !$0.completed && TodoDue.isOverdue($0.due) }
            let info = BadgeInfo(text: "\(done)/\(total)",
                                 isAllDone: done == total && total > 0,
                                 hasOverdue: overdue)
            todoBadgeInfo[id] = info
            todoBadgeAt[id] = now
            return info
        case "invoice":
            if let count = badgeCount(of: id) {
                return BadgeInfo(text: "\(count)", isAllDone: false)
            }
            return nil
        default:
            return nil
        }
    }

    /// 缓存过期时在后台重数。body 先继续显示旧数字。
    ///
    /// 路径在主线程取好再丢到后台：`portalCountPath` 读的是 AppDelegate 的浏览记录。
    /// 写回前再对一次路径，避免「数的是子目录、用户已经返回根目录」把旧结果盖上去。
    func scheduleBadgeRefresh(_ id: String) {
        guard badgeRefreshQueued.insert(id).inserted else { return }
        let path = portalCountPath?(id) ?? (str("folderPath", of: id) ?? "")
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let n = DirectoryScan.visibleCount(in: path)
            DispatchQueue.main.async {
                guard let self else { return }
                self.badgeRefreshQueued.remove(id)
                let current = self.portalCountPath?(id) ?? (self.str("folderPath", of: id) ?? "")
                guard current == path else { return }
                self.storeBadgeCount(id, n)
            }
        }
    }

    /// 真正去列目录的那一步。
    /// ⚠️ 只应被 `badgeCount` 的**冷缓存**调用 —— 千万别在每次 body 上直接调它。
    ///
    /// 口径走 `DirectoryScan`（与网格列表、自适应高度同一份），
    /// 别在这里再写一遍 `.filter { !$0.hasPrefix(".") }` —— 那就是分叉的开始。
    func countDirectoryEntries(of id: String) -> Int {
        guard str("type", of: id) == "portal" else { return 0 }
        let path = portalCountPath?(id) ?? (str("folderPath", of: id) ?? "")
        return DirectoryScan.visibleCount(in: path)
    }

}
