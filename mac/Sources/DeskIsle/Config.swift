import Foundation
import Combine
import CoreGraphics
import DeskIsleCore
import DeskIsleLayout   // LayoutEngine.normalizedAlignMode：排列模式归一化

/// 配置的唯一真值：以字典持有原始 JSON，读写全程保留未知字段，
/// 避免用 Codable 子集重编码时把 Electron 版的字段丢掉。
///
/// 注意：`raw` 不是 @Published。UI 关心的变化（置顶/待办/便签/分区增删）通过
/// `updateUI` 递增 `revision` 触发重渲染；纯位置变化走 `updateQuiet`，不触发重渲染
/// （拖动时窗口每帧都会 didMove，若每次都重渲染整棵树会卡）。
final class Config: ObservableObject {
    @Published var revision = 0
    var raw: [String: Any] = [:]
    let url: URL
    /// 最近一次本应用落盘的时间。配置热重载用它区分「自己写的」和「外部改的」：
    /// 自己保存会触发文件 watcher，若不区分就会 save → watcher → rebuild 的自触发死循环。
    var lastSaveTime = Date.distantPast
    /// 「显示/隐藏分区」（幽灵模式）—— 临时内存态，不落盘（重启默认全部显示）。
    /// 多显示器下**按屏独立**：每台显示器各自控制自己屏内分区的显隐，
    /// 因此存的是「已隐藏的显示器 ID 集合」而不是一个全局布尔。
    /// 需可观察，以便顶栏眼睛按钮的高亮态随切换刷新。
    @Published var hiddenScreens: Set<CGDirectDisplayID> = []

    /// 指定显示器上的分区当前是否处于隐藏态。
    func isScreenHidden(_ screenID: CGDirectDisplayID) -> Bool {
        hiddenScreens.contains(screenID)
    }

    /// 设置指定显示器上分区的显隐。
    func setScreenHidden(_ screenID: CGDirectDisplayID, _ hidden: Bool) {
        if hidden { hiddenScreens.insert(screenID) } else { hiddenScreens.remove(screenID) }
    }

    /// 切换指定显示器上分区的显隐。
    func toggleScreenHidden(_ screenID: CGDirectDisplayID) {
        setScreenHidden(screenID, !isScreenHidden(screenID))
    }

    /// 显示器被拔掉后清理其隐藏态，避免 ID 复用导致误判。
    func pruneHiddenScreens(keeping ids: Set<CGDirectDisplayID>) {
        let next = hiddenScreens.intersection(ids)
        if next != hiddenScreens { hiddenScreens = next }
    }

    // 存储属性集中留在类型声明里。Swift 扩展不能放存储属性。
    /// 当前在线显示器的几何 + 稳定键。**由 AppDelegate 注入**。
    ///
    /// 为什么要注入而不是让 Config 自己去问 `NSScreen`：迁移判据（「这坨坐标原本属于哪块屏」）
    /// 是纯逻辑，放在 `DeskIsleCore.ScreenKeyMigration` 里可以被单测覆盖 ——
    /// 这类代码写错不报错，只表现为「某次重启后布局莫名其妙变了」，事后无法复现，
    /// 只能靠断言兜住。Config 只做字典搬运。
    ///
    /// 未注入时返回空集合 = 迁移一律推迟（宁可不迁，也不要瞎判）。
    var liveScreenGeometries: () -> [ScreenGeometry] = { [] }
    /// 运行时 ID → 稳定键。**由 AppDelegate 注入**（同一个注入点）。
    ///
    /// 未注入时退化为 `String(displayID)`，即「按屏表」仍按旧格式读写 —— 与 v3 行为一致，
    /// 不会因为漏注入而崩，也不会把表写坏。
    var stableKeyForDisplay: (CGDirectDisplayID) -> String = { String($0) }
    /// 本次加载是否发生过结构迁移（调用方据此决定是否立刻落盘一次）。
    var didMigrate = false
    /// 历史快照保留份数
    let historyKeepCount = 20
    /// 相邻两次快照的最小间隔（秒）：拖动分区、连续调设置会高频保存，
    /// 没有这个闸门会把 20 份名额瞬间用完。
    let historyMinInterval: TimeInterval = 60
    var lastHistoryAt = Date.distantPast
    /// 标题栏徽标计数的缓存。
    ///
    /// **为什么必须缓存**：`badgeCount` 是在 **SwiftUI body 里**求值的
    /// （`PartitionView.header` 属于 `body`，且折叠态也照样渲染 header），
    /// 而 `config` 是全局 `@ObservedObject` —— 任何 `updateUI` 都会让**所有**分区重算 body。
    /// 不缓存的话，「在便签里敲一个字」就等于「每个 portal 分区各列一次目录」，
    /// 映射到大目录（数千条）时输入会立刻发黏。
    ///
    /// 失效 / 更新走两路：
    /// 1. **扫描写回**：列表扫完后 `storeBadgeCount` 直接记下可见条目数。
    ///    不要先清缓存再等 body 重算 —— 那会在主线程把同一个目录再列一遍。
    /// 2. **兜底 TTL**：折叠分区不参与目录监视。过期后先交还旧数字，
    ///    重新计数放到后台，避免在 SwiftUI body 里 `contentsOfDirectory`。
    var badgeCounts: [String: Int] = [:]
    var badgeCountedAt: [String: Date] = [:]
    /// todo 徽标（已完成/总数 + 过期）比 portal 便宜，但 SwiftUI body 每次都会问；
    /// 缓存下来，配置一变就整体作废，跨零点再由短 TTL 兜底刷新。
    var todoBadgeInfo: [String: BadgeInfo] = [:]
    var todoBadgeAt: [String: Date] = [:]
    /// 已经在后台重数、还没写回的分区。避免每次 body 都再排一次。
    var badgeRefreshQueued: Set<String> = []
    /// portal 徽标该去数**哪个目录**：由 AppDelegate 注入（正在浏览子目录时 = 那个子目录）。
    ///
    /// 徽标压在列表正上方，两者必须是同一个数。数「配置里的根目录」时，
    /// 用户一进子目录就会出现「上面写 10、下面列 3 个」。
    /// 未注入时回退到根目录（单测 / 早期启动阶段）。
    var portalCountPath: ((_ id: String) -> String)?

    init(url: URL) { self.url = url }
}

/// 待办条目视图模型。
struct TodoVM: Identifiable {
    let id: String
    let text: String
    let completed: Bool
    let priority: String
    /// `yyyy-MM-dd`。没有这个键的旧条目就是没日期。
    let due: String?
}

extension Config {
    func todos(of id: String) -> [TodoVM] {
        guard let p = partition(id), let arr = p["todos"] as? [[String: Any]] else { return [] }
        return arr.map {
            TodoVM(id: ($0["id"] as? String) ?? UUID().uuidString,
                   text: ($0["text"] as? String) ?? "",
                   completed: ($0["completed"] as? Bool) ?? false,
                   priority: ($0["priority"] as? String) ?? "medium",
                   due: $0["due"] as? String)
        }
    }

    func invoices(of id: String) -> [[String: Any]] {
        guard let p = partition(id), let arr = p["invoices"] as? [[String: Any]] else { return [] }
        return arr
    }
}
