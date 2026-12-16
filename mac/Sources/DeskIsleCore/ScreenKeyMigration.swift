import Foundation

/// 一块显示器在「归属迁移」判据里需要的全部信息。
///
/// `key` 是**稳定键**（mac 侧是 `CGDisplayCreateUUIDFromDisplayID` 派生的 UUID 串），
/// 重启 / 插拔 / 换接口都不变；`displayID` 是本次开机由系统**临时分配**的数字，
/// 两次开机之间可能指向另一块屏 —— 这正是「重启后分区跑到别的屏、宽高被按那块屏重算」
/// 的根因。判据里两个都要：前者用来落盘，后者用来跟旧配置里的数字对上话。
public struct ScreenGeometry: Equatable {
    /// 稳定键（落盘用）。
    public let key: String
    /// 本次开机的运行时 ID（`CGDirectDisplayID`）。
    public let displayID: UInt32
    /// 整屏宽（pt，`NSScreen.frame.width`）。分区坐标是「屏幕相对」的，故用整屏而非可用区。
    public let width: Double
    /// 整屏高（pt，`NSScreen.frame.height`）。
    public let height: Double
    /// 是否内置屏。老配置找不到归属时，外接屏比内置屏更可能是原屏（内置屏尺寸固定，
    /// 而「布局漂移」几乎总是发生在外接屏上）。
    public let isBuiltin: Bool
    /// 这块屏在「自适应宽度」模式下的**标准列宽**（=（屏宽 − 边距×2）/ 列数，floor）。
    ///
    /// 这是归属判据里最硬的一枚指纹：364 只可能生于 1920 的屏（1680 的屏算出来是 316），
    /// 而越界距离在「布局恰好贴着两块屏的可用区排」时只有几个点的差距，几乎没有区分度。
    /// 由调用方注入（Config 不知道列数与宽度模式的设置）；0 = 不参与判据
    /// （固定宽度模式 / 无法计算）。
    public var standardColumnWidth: Double

    public init(key: String, displayID: UInt32, width: Double, height: Double, isBuiltin: Bool,
                standardColumnWidth: Double = 0) {
        self.key = key
        self.displayID = displayID
        self.width = width
        self.height = height
        self.isBuiltin = isBuiltin
        self.standardColumnWidth = standardColumnWidth
    }

    /// 面积，用于「越界一样多时选更接近的那块」。
    var area: Double { max(0, width) * max(0, height) }
}

/// 「分区的归属屏」从旧格式迁到稳定键时的**全部判据** —— 纯逻辑，不碰 AppKit。
///
/// 为什么必须能单测：这段代码错了不会报错，只会表现为「某次重启后布局莫名其妙变了」，
/// 而那一刻的现场（当时的屏幕集合、旧配置）事后无法复现。判据写死的代价太高。
public enum ScreenKeyMigration {

    /// 坐标比对容差（pt）。配置里的 x/y/宽高都是取整后的整数，
    /// 屏幕尺寸也可能因为缩放取整而差 1pt；不留容差会把「刚好贴边」判成越界。
    public static let tolerance: Double = 1.0

    /// 一段「屏幕相对坐标」在某块屏上的**越界距离**（左 + 上 + 右 + 下，超出部分之和）。
    ///
    /// 为什么用「越界距离」而不是「装得下 / 装不下」：真实布局几乎总是**贴着可用区**排的，
    /// 而可用区比整屏小（菜单栏 + Dock），于是一份为 1920×1080 屏做的布局，
    /// 高度 1055 在 1080 的整屏上也「装不下」。二值判据会把这种情况一律判成不可信，
    /// 连续量才能表达「外接屏溢 75、内置屏溢 105」这种**可比较**的证据。
    public static func overflow(x: Double, y: Double, width: Double, height: Double,
                               in screen: ScreenGeometry) -> Double {
        // 原点为负（手改配置 / 旧版本允许拖出屏幕）也算越界：这坨坐标不是为这块屏准备的。
        let left = max(0, -x)
        let top = max(0, -y)
        let right = max(0, x + width - screen.width)
        let bottom = max(0, y + height - screen.height)
        return left + top + right + bottom
    }

    /// 单项匹配结果。
    public struct Match: Equatable {
        public let screen: ScreenGeometry
        /// 越界距离，0 表示完整落在屏内。
        public let overflow: Double
        /// 是否完整落在屏内（含容差）。
        public var fits: Bool { overflow <= tolerance }
    }

    /// 迁移决策：挑中哪块屏 + 这个结论**可不可信**。
    public struct Decision: Equatable {
        public let match: Match
        /// 是否允许据此**改写落盘归属**。
        /// `false` 时调用方只能「临时把窗口寄放在这块屏上」—— 归属必须原样保留，
        /// 等屏幕集合齐了再判（登录早期只枚举出内置屏是常态）。
        public let confident: Bool
    }

    /// 为一段坐标挑最可能来源的屏幕，并判断这次结论可不可信。
    public static func decide(x: Double, y: Double, width: Double, height: Double,
                             preferredKey: String?,
                             candidates: [ScreenGeometry]) -> Decision? {
        decideBox(x: x, y: y, width: width, height: height,
                  dominantWidth: dominantWidth([width]),
                  preferredKey: preferredKey, candidates: candidates)
    }

    /// 为「旧数字 ID 相同的**一组**分区」整体挑一次屏。
    ///
    /// 为什么要按组判而不是逐个判：同一组分区共享一份排版，几乎必然生在同一块屏上。
    /// 逐个判时，小分区（两块屏都装得下）会被「面积更接近」的错觉拉去小屏，
    /// 结果同一组布局**一半在内置屏、一半在外接屏** —— 比整体判错更难收拾。
    /// 证据合并的办法：取整组的包围盒比越界，取组内出现最多的宽度比指纹。
    public static func decideGroup(rects: [(x: Double, y: Double, width: Double, height: Double)],
                                   preferredKey: String?,
                                   candidates: [ScreenGeometry]) -> Decision? {
        guard !rects.isEmpty else { return nil }
        let minX = rects.map { $0.x }.min() ?? 0
        let minY = rects.map { $0.y }.min() ?? 0
        let maxX = rects.map { $0.x + $0.width }.max() ?? 0
        let maxY = rects.map { $0.y + $0.height }.max() ?? 0
        return decideBox(x: minX, y: minY, width: maxX - minX, height: maxY - minY,
                         dominantWidth: dominantWidth(rects.map { $0.width }),
                         preferredKey: preferredKey, candidates: candidates)
    }

    private static func decideBox(x: Double, y: Double, width: Double, height: Double,
                                  dominantWidth: Double?, preferredKey: String?,
                                  candidates: [ScreenGeometry]) -> Decision? {
        guard !candidates.isEmpty else { return nil }

        // ① 宽度指纹（最硬的证据，命中即采信）。
        //    布局的列宽几乎总是「某块屏的标准列宽」—— 它是 autoFit / 对齐时按屏算出来写回的。
        //    唯一命中的屏就是原屏，这与越不打界无关：布局可能被用户拖得不满屏。
        if let dw = dominantWidth, dw > 0 {
            let hits = candidates.filter {
                $0.standardColumnWidth > 0 && abs($0.standardColumnWidth - dw) <= tolerance
            }
            if hits.count == 1, let hit = hits.first {
                let m = Match(screen: hit,
                              overflow: overflow(x: x, y: y, width: width, height: height, in: hit))
                return Decision(match: m, confident: true)
            }
            // 命中 0 块或多块（同宽双屏）都说明宽度没有区分度 → 落回越界判据
        }

        let scored = candidates.map { s in
            Match(screen: s, overflow: overflow(x: x, y: y, width: width, height: height, in: s))
        }
        let rectArea = max(0, width) * max(0, height)
        guard let best = scored.min(by: { lhs, rhs in
            if lhs.overflow != rhs.overflow { return lhs.overflow < rhs.overflow }
            // 越界打平时，旧归属还在场就认旧归属 —— 没有证据就不要动用户的布局
            if let pk = preferredKey {
                if lhs.screen.key == pk { return true }
                if rhs.screen.key == pk { return false }
            }
            let dl = abs(lhs.screen.area - rectArea), dr = abs(rhs.screen.area - rectArea)
            if dl != dr { return dl < dr }
            return !lhs.screen.isBuiltin && rhs.screen.isBuiltin
        }) else { return nil }

        if let pk = preferredKey, let pref = scored.first(where: { $0.screen.key == pk }) {
            if pref.screen.key == best.screen.key {
                // 结论是「维持现状」。但**维持现状 ≠ 有资格把现状固化下来**：
                // 登录早期往往只枚举出内置屏，此时一份为外接屏排的布局在它身上必然溢出
                // （实测 1055 高的分区在 1050 的屏上溢 5pt）—— 那一刻既没有理由改归属，
                // 也不该把「内置屏」写死进配置。只有几何讲得通（`fits`）才允许固化。
                return Decision(match: best, confident: best.fits)
            }
            return Decision(match: best, confident: best.overflow + tolerance < pref.overflow)
        }
        return Decision(match: best, confident: best.fits)
    }

    /// 组内出现最多的宽度（±1pt 内视为同一宽度）。并列或为空 → nil，不做指纹判据。
    static func dominantWidth(_ widths: [Double]) -> Double? {
        // 按相邻差 ≤1pt 聚簇（先排序，保证「±1pt 内算同一宽度」是真的传递关系）。
        // 早期用 Int(w.rounded()) 分桶，315.4 / 316.4 会被拆成两桶、指纹判据失效。
        let sorted = widths.sorted()
        var clusters: [[Double]] = []
        var current: [Double] = []
        for w in sorted {
            if let last = current.last, w - last > 1.0 {
                clusters.append(current)
                current = [w]
            } else {
                current.append(w)
            }
        }
        if !current.isEmpty { clusters.append(current) }

        var best: (count: Int, value: Double)?
        var tied = false
        for cluster in clusters {
            let value = (cluster.reduce(0, +) / Double(cluster.count)).rounded()
            if let b = best {
                if cluster.count > b.count {
                    best = (cluster.count, value)
                    tied = false
                } else if cluster.count == b.count {
                    tied = true
                }
            } else {
                best = (cluster.count, value)
            }
        }
        guard let b = best, !tied else { return nil }
        return b.value
    }

    /// 把「分区迁移过程中观察到的 旧数字 ID → 稳定键」汇总成票。
    ///
    /// 为什么需要投票：旧配置里每块屏都是一个数字，而数字在重启后会被系统重新分配。
    /// 唯一还能反过来指认「这个数字当时是哪块屏」的证据，就是**挂在这个数字下的分区坐标**
    /// 现在贴合哪块屏。多个分区指向同一结论时可信度高；
    /// 同一个数字被投给了不同的屏（说明这串数字在配置里本来就已经自相矛盾）→ 该票作废，
    /// 宁可退回到「按当前 ID 解析」的弱证据，也不要凭一个自相矛盾的多数决去改用户布局。
    public static func tallyVotes(_ pairs: [(legacy: String, key: String)]) -> [String: String] {
        var votes: [String: Set<String>] = [:]
        for p in pairs {
            guard !p.legacy.isEmpty, !p.key.isEmpty else { continue }
            votes[p.legacy, default: []].insert(p.key)
        }
        var result: [String: String] = [:]
        for (legacy, keys) in votes where keys.count == 1 {
            result[legacy] = keys.first
        }
        return result
    }

    /// 旧数字 ID → 稳定键。
    ///
    /// - 先看票（分区的实际归属）：这是唯一能跨重启指认「它是谁」的证据；
    /// - 再按本次开机的 ID 解析：数字此刻确实指向某块屏时，就认它是那块。
    ///
    /// 注意后者的局限：如果这个数字在两次开机之间换了主人，它会指错 ——
    /// 这也正是上一版把 `screenId` 直接当持久标识用的 bug。所以这里只把它当**弱证据**，
    /// 仅用于「按屏设置表」这类丢了也只是要重设一次的轻量数据（对齐模式 / 锁定 / 顶栏显隐）。
    public static func resolveLegacyDisplayID(_ legacy: String,
                                              votes: [String: String],
                                              screens: [ScreenGeometry]) -> String? {
        if let voted = votes[legacy] { return voted }
        if let byID = screens.first(where: { String($0.displayID) == legacy }) { return byID.key }
        return nil
    }

    /// 接上新显示器后，若**多名**分区的 `screenKey` 一起落到某块新屏上，
    /// 且与各自的 `createdScreenKey` 不符 → 视为误挂（旧 didMove / 系统挪窗），
    /// 返回应回滚到创建屏的下标。
    ///
    /// - Parameters:
    ///   - screenKeys: 分区当前归属（与 `createdKeys` 等长）
    ///   - createdKeys: 创建时所在屏；空串 = 尚未记录，不参与判定
    ///   - newlyAppearedKeys: 本轮刚出现的屏稳定键
    /// - Returns: 需要把 `screenKey` 改回 `createdKeys[i]` 的下标列表
    ///
    /// 门槛：至少 2 个受害分区，**或**所有已记录创建屏的分区全部受害
    /// （单分区布局被整锅端走时也要救）。
    public static func indicesForMassReassignRevert(screenKeys: [String],
                                                    createdKeys: [String],
                                                    newlyAppearedKeys: Set<String>) -> [Int] {
        precondition(screenKeys.count == createdKeys.count)
        guard !newlyAppearedKeys.isEmpty else { return [] }
        var victims: [Int] = []
        var tracked = 0
        for i in screenKeys.indices {
            let created = createdKeys[i]
            guard !created.isEmpty else { continue }
            tracked += 1
            let current = screenKeys[i]
            if !current.isEmpty,
               newlyAppearedKeys.contains(current),
               current != created {
                victims.append(i)
            }
        }
        guard !victims.isEmpty else { return [] }
        if victims.count >= 2 || victims.count == tracked { return victims }
        return []
    }
}
