import Foundation
import CoreGraphics

/// 三端共享的排版基准。
///
/// ⚠️ **`align` / `snapPartition` / `findFreeSlot` / `ensurePartitionsInBounds` 必须全部引用这里**，
/// 不允许任何一处自己写数值 —— 历史上 `snapPartition` 曾自用 `margin=24 / gap=12`，
/// 直接导致「新建分区间隔偏小、换行后与左侧间隔偏大」。
public enum Layout {
    public static let margin: CGFloat = 16
    public static let gap: CGFloat = 16
}

/// 分区尺寸与内容高度的计算口径。
/// 全部为纯函数（无副作用、不读全局状态），因此可以直接单测 —— 见 `Tests/DeskIsleLayoutTests`。
///
/// ⚠️ 这里的常数同时被**视图布局**（`PartitionView` 的 padding / 行高）与
/// **自适应高度**（`AppDelegate.autoFitHeight`）使用。改任意一个都必须同步另一边，
/// 否则会出现「点了自适应，但内容还是被裁剪 / 留白过多」。
public enum PartitionMetrics {
    /// 标题栏固定高度（折叠态窗口高度也是它）
    public static let headerHeight: CGFloat = 40
    /// 分区最小高度
    public static let minHeight: CGFloat = 150
    /// 标题栏与内容之间的分隔线，计入内容高度。
    public static let sectionDividerHeight: CGFloat = 1
    /// 四种分区内容区共用的上下留白。默认高度下顶边和底边距离一致。
    public static let contentInset: CGFloat = 6
    /// 标题栏下第一行内容的上留白。第二行和第三行改成同高后，这段留白收进各自的行高里。
    public static let chromeFirstRowTopInset: CGFloat = 0
    /// 标题栏下第一行内容与其底部分隔线之间的空隙。两行同高后不再单独加这段。
    public static let chromeFirstRowBottomGap: CGFloat = 0
    /// 第三行分隔线下方补的空隙。
    public static let chromeSecondRowGap: CGFloat = 3
    /// 第二行、第三行共用高度。两行都按这个高度排，分隔线上下的行带一致。
    public static let chromeRowHeight: CGFloat = 20
    /// 网格左右内边距
    public static let gridPadding: CGFloat = 6
    /// 网格列间距
    public static let gridSpacing: CGFloat = 4
    /// 网格行间距。两行之间只留很窄的空隙，避免图标和文件名之间空出一大截。
    public static let gridRowSpacing: CGFloat = 4
    /// 网格文件图标边长。默认 4 列、每列约 72pt 时仍放得下。
    public static let gridIconSize: CGFloat = 32
    /// 网格 tile 高度：图标 32 + 间距 2 + 文件名约 12。
    /// 第三行路径常驻后，默认高度 200 仍要放下两行网格。
    public static let gridTileHeight: CGFloat = 46
    /// 网格单行高度（tile + 行间距），给仍按「行高 × 行数」估算的旧口径用。
    public static let gridRowHeight: CGFloat = 50
    /// 网格 tile 的最小宽度（决定每行几列）。默认宽 316 时正好 4 列。
    public static let gridTileWidth: CGFloat = 72
    /// 内容区顶部固定高度：工具栏 20 + 分隔线 1 + 路径行 20 + 分隔线 1 + 第三行下空隙 3。
    public static let gridToolbarHeight: CGFloat = 45

    // MARK: 便签（notes）度量
    //
    // 下面这几个常数是**在 13pt 系统字体下实测标定**的（不是拍脑袋）：
    //   · 行高：`ascent(12.568) − descent(−2.742) = 15.31`，向上取整 **16**；
    //     实测 21 行文本排版高度 = 336 = 21 × 16，逐行相加与整段一致（无额外段间距）。
    //   · 半角：`192.168.102.193` 实测 6.52/字符、`root oFcHQb3Z` 7.26、字母 a 7.10 → 取 **7.2**。
    //   · 全角：汉字「字」实测 12.90/字符（≈ 字号 13 × 0.99）→ 取 **12.9**。
    //
    // ⚠️ 曾经这里只有一个 `charWidth = 7.2` 并按 `text.count / 每行容量` 估算，
    // 于是中文被低估 1.79 倍、**硬换行 `\n` 被完全忽略**：一份 21 行的账号清单
    // 被算成 4 行 → 高度 104 → 被 `minHeight`(150) 夹住 → 用户点「自适应高度」**一个像素都不动**。

    /// 便签文本左右留白（`TextEditor` 的 `.padding(8)` + `NSTextView` 的 `lineFragmentPadding`）
    public static let notesSidePadding: CGFloat = 13
    /// 便签行高（13pt 系统字体实测 15.31，向上取整）
    public static let notesLineHeight: CGFloat = 16
    /// 便签第二行字数状态栏高度，与其它分区第二行同为 20。
    public static let notesStatusHeight: CGFloat = 20
    /// 便签固定高度：分隔线 1 + 第二行 20 + 分隔线 1 + 行下空隙 3 + 底留白 6 = 31
    public static let notesVerticalPadding: CGFloat = 31
    /// 13pt 下**半角**字符平均宽度（实测）
    public static let notesHalfWidth: CGFloat = 7.2
    /// 13pt 下**全角**字符宽度（实测）
    public static let notesFullWidth: CGFloat = 12.9

    /// 每行能放几个 tile：可用宽度按 tile 宽 + 列间距向下取整，至少 1 列。
    public static func gridColumns(width: CGFloat) -> Int {
        let available = width - 2 * gridPadding
        return max(1, Int((available + gridSpacing) / (gridTileWidth + gridSpacing)))
    }

    // MARK: 自适应宽度（分区基准宽度）

    /// 「自适应均分」模式下的分区宽度：屏幕宽度按列数均分，列间与屏幕两侧各留 `gap`。
    ///
    /// ⚠️ 宽度是**屏幕宽度的函数**：1920 的屏 → 364，1512 的屏 → 285。
    /// 所以调用方必须传「分区所在屏」的宽度。传「鼠标所在屏」会让同一个分区
    /// 在不同时刻算出不同宽度 —— 这就是「重启后分区宽度偶发变化」的根因。
    ///
    /// 间距数 = 列数 + 1：列与列之间 (cols − 1) 个，再加屏幕左右两侧各一个。
    public static func autoColumnWidth(screenWidth: CGFloat, columns: Int,
                                       gap: CGFloat = 16, minimum: CGFloat = 200) -> CGFloat {
        let cols = max(1, columns)
        // 拿不到屏宽（0 / 负数）时按 1920 兜底，避免算出负宽度
        let available = screenWidth > 0 ? screenWidth : 1920
        let calculated = floor((available - CGFloat(cols + 1) * gap) / CGFloat(cols))
        return max(minimum, calculated)
    }

    /// 网格内容块高度：n 行 tile，行间才加间距。
    public static func gridBodyHeight(rows: Int) -> CGFloat {
        let r = max(0, rows)
        if r == 0 { return 0 }
        return CGFloat(r) * gridTileHeight + CGFloat(r - 1) * gridRowSpacing
    }

    /// portal 的内容高度 = 分隔线 + 上下留白 + 工具栏 + 路径行 + 网格内容。
    public static func gridContentHeight(count: Int, width: CGFloat) -> CGFloat {
        let cols = gridColumns(width: width)
        let rows = Int(ceil(Double(max(0, count)) / Double(cols)))
        return sectionDividerHeight + contentInset + gridToolbarHeight + gridBodyHeight(rows: rows)
    }

    /// 列表视图单行高度：12pt 文本约 15，上下各留 3，合计 **22**。
    /// 行距只比文字略高一点，避免默认高度里为了铺满把行撑得太空。
    ///
    /// ⚠️ 列表是「一行一条」，网格是「按 tile 宽换行」—— 两者行数差好几倍。
    /// 自适应时按错了视图口径，就会出现「30 个文件只给了 3 行的高度 / 空出一大截」。
    public static let listRowHeight: CGFloat = 22

    /// portal **列表视图**的内容高度 = 分隔线 + 上下留白 + 工具栏 + 路径行 + 条目数 × 行高。
    public static func listContentHeight(count: Int) -> CGFloat {
        sectionDividerHeight + contentInset + gridToolbarHeight + CGFloat(max(0, count)) * listRowHeight
    }

    /// 用户可填的**任一分区高度**的统一夹取：硬下限 140，上限 = 屏幕可用高 - 60。
    ///
    /// 「分区默认高度」与「分区最小高度」共用这一条 —— 只给最小高度夹上限、默认高度不管时，
    /// 填 5000 会出现「最小高度被夹成 990、默认高度仍是 5000」的自相矛盾：
    /// 新建的分区照样比屏幕还高，而「未设置时最小高度跟随默认高度」这条承诺也对不上。
    public static func clampedPartitionHeight(_ value: CGFloat, visibleScreenHeight: CGFloat) -> CGFloat {
        let cap = max(140.0, visibleScreenHeight - 60)
        return min(max(140.0, value), cap)
    }

    /// 用户「分区最小高度」的**上限夹取**：不得超过屏幕可用高 - 60。
    ///
    /// 没有这条时，用户填 5000 就会让自适应把窗口顶得比屏幕还高（且此时 `windowHeight`
    /// 的上限也失效 —— 两个下限取较大值，5000 反而成了结果）。
    /// 硬下限 140 与「分区默认高度」的可输入下限一致，两端同值。
    public static func clampedUserMinHeight(_ userMin: CGFloat, visibleScreenHeight: CGFloat) -> CGFloat {
        clampedPartitionHeight(userMin, visibleScreenHeight: visibleScreenHeight)
    }

    /// 便签内容高度：**先按 `\n` 硬换行拆行，再对每行按显示宽度估算折行数**。
    ///
    /// ⚠️ 两个历史坑，缺一都会让「自适应高度」形同虚设：
    /// 1. **`\n` 是硬换行**，必须一行算一行。用 `text.count / 每行容量` 滚动估算会把
    ///    多行清单（如账号列表）压成两三行；
    /// 2. **中文（全角）宽度是半角的 1.79 倍**，统一按 7.2 算会让中文段落严重低估。
    public static func notesContentHeight(text: String, width: CGFloat) -> CGFloat {
        let lines = notesVisualLineCount(text: text, width: width)
        return CGFloat(lines) * notesLineHeight + notesVerticalPadding
    }

    /// 便签文本在给定宽度下占用的**视觉行数**（硬换行 + 自动折行，空行也占一行）。
    public static func notesVisualLineCount(text: String, width: CGFloat) -> Int {
        let available = max(notesFullWidth, width - 2 * notesSidePadding)
        var lines = 0
        for raw in text.components(separatedBy: "\n") {
            // 兼容从别处粘进来的 CRLF —— 尾部的 `\r` 不是可见字符，不能计宽
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            lines += wrappedLineCount(line, available: available)
        }
        return max(1, lines)
    }

    /// 单行（无 `\n`）占用的视觉行数：空行也占 1 行。
    static func wrappedLineCount(_ line: String, available: CGFloat) -> Int {
        if line.isEmpty { return 1 }
        let w = visualWidth(of: line)
        guard w > 0 else { return 1 }
        return max(1, Int(ceil(Double(w) / Double(available))))
    }

    /// 按「半角 7.2 / 全角 12.9」累加出的显示宽度（点）。
    static func visualWidth(of line: String) -> CGFloat {
        var w: CGFloat = 0
        for scalar in line.unicodeScalars {
            w += isFullWidth(scalar.value) ? notesFullWidth : notesHalfWidth
        }
        return w
    }

    /// 是否按「全角」计宽：CJK / 假名 / 韩文 / 全角标点 / Emoji。
    /// 用的是常见 East Asian Width 区段近似 —— 只用于高度估算，不必逐字符精确。
    static func isFullWidth(_ value: UInt32) -> Bool {
        switch value {
        case 0x1100...0x115F,      // 韩文字母
             0x2E80...0x33FF,      // CJK 部首 · 康熙部首 · 中日韩符号 · 假名 · 注音
             0x3400...0x4DBF,      // CJK 扩展 A
             0x4E00...0x9FFF,      // CJK 统一表意
             0xA000...0xA4CF,      // 彝文
             0xAC00...0xD7A3,      // 韩文音节
             0xF900...0xFAFF,      // CJK 兼容表意
             0xFE30...0xFE6F,      // CJK 兼容形式
             0xFF00...0xFF60,      // 全角 ASCII / 全角标点
             0xFFE0...0xFFE6,      // 全角货币符号等
             0x1F000...0x1FAFF,    // Emoji（13pt 下约合一个全角宽）
             0x20000...0x3FFFD:    // CJK 扩展 B 及以后
            return true
        default:
            return false
        }
    }

    // ── 待办（todo）度量 ──────────────────────────────────────────────
    // 按 TodoView.swift 实测渲染：
    // - 顶部输入框行：TextField 16 + padding 6 = 22
    // - 筛选栏：按钮 16 + padding 2 + bottom 2 = 20
    // - 分割线与间距：1
    // - ScrollView 垂直边距：4
    // 固定开销：分隔线 1 + 底留白 6 + 输入栏 20 + 分割线 1 + 筛选栏 20 + 分割线 1 + 第三行下空隙 3 = 52
    // 单条目 TodoRow：12pt 文字 + 14pt 圆圈，行高 22
    // 折叠分组条「已完成 (N)」：22
    // 空状态「暂无待办」图表：68

    /// 待办内容区固定组件总高度（分隔线 + 上下留白 + 输入栏 + 分割线 + 筛选栏 + 分割线 + 第二行下空隙）
    public static let todoChromeHeight: CGFloat = 52

    /// 待办单条目高度
    public static let todoRowHeight: CGFloat = 22

    /// 待办长文本多行额外高度（折行 2 行时）
    public static let todoMultilineExtraHeight: CGFloat = 16

    /// 折叠的「已完成 (N)」分组头高度
    public static let todoCompletedHeaderHeight: CGFloat = 22

    /// 空状态占位高度
    public static let todoEmptyContentHeight: CGFloat = 68

    /// 待办条目里**文本能用**的宽度 = 整行宽 − 勾选框 / 优先级点 / 间距 / 外边距等固定占位。
    ///
    /// 原先这个 77 是写在 `AppDelegate.autoFitHeight` 里的裸数字，改视图就要回去翻调用点。
    /// 收在这里是为了让「待办」这一块的所有度量和「便签 / 网格 / 列表」一样有单一来源。
    public static let todoRowReservedWidth: CGFloat = 77

    /// 待办条目里**会折成两行**的条数（`TodoRow` 是 `.lineLimit(2)`，最多两行）。
    ///
    /// ⚠️ 判定必须用**实测字宽**（半角 7.2 / 全角 12.9），不能像原先那样
    /// 用「字符数 > 可用宽 ÷ 13」。13 只对中文碰巧成立（全角实测 12.9），
    /// 英文 / 数字实际只有 7.2 —— 每行容量被低估约 1.8 倍，
    /// 于是大量**根本没折行的英文待办被误判成折行**，每条多算 16pt，自适应出来底部空一大截。
    ///
    /// Windows 侧不参与：它的 `DisplayText` 是 `TextTrimming="CharacterEllipsis"`
    /// 单行截断，本来就不会折行，不需要这项补偿。
    public static func todoMultilineCount(texts: [String], width: CGFloat) -> Int {
        let available = max(notesFullWidth, width - todoRowReservedWidth)
        return texts.filter { visualWidth(of: $0) > available }.count
    }

    /// 待办内容高度完整计算（支持区分未完成数、已完成数与折叠状态）
    public static func todoContentHeight(
        uncompletedCount: Int,
        completedCount: Int = 0,
        isCompletedCollapsed: Bool = true,
        multilineCount: Int = 0
    ) -> CGFloat {
        let unc = max(0, uncompletedCount)
        let comp = max(0, completedCount)

        if unc == 0 && comp == 0 {
            return todoChromeHeight + todoEmptyContentHeight
        }

        var h = todoChromeHeight + CGFloat(unc) * todoRowHeight + CGFloat(max(0, multilineCount)) * todoMultilineExtraHeight
        if comp > 0 {
            h += todoCompletedHeaderHeight
            if !isCompletedCollapsed {
                h += CGFloat(comp) * todoRowHeight
            }
        }
        return h
    }

    /// 待办内容高度简易版本（兼容单参数调用与基准测试）
    public static func todoContentHeight(count: Int) -> CGFloat {
        let c = max(0, count)
        if c == 0 {
            return todoChromeHeight + todoEmptyContentHeight
        }
        return todoChromeHeight + CGFloat(c) * todoRowHeight
    }

    // ── 发票（invoice）度量 ──────────────────────────────────────────
    // 搜索栏 20、分隔线 1、筛选栏 20、分隔线 1、第三行下空隙 3 → chrome 45
    // 单行：圆圈 + 抬头 + 日期 + 金额，行高 22，和待办同一档
    public static let invoiceChromeHeight: CGFloat = 45
    public static let invoiceDateColumnWidth: CGFloat = 48
    public static let invoiceAmountColumnWidth: CGFloat = 80
    public static let invoiceActionColumnWidth: CGFloat = 16
    public static let invoiceRowHeight: CGFloat = 22
    public static let invoiceReimbursedHeaderHeight: CGFloat = 22
    public static let invoiceEmptyContentHeight: CGFloat = 64

    public static func invoiceContentHeight(count: Int) -> CGFloat {
        invoiceContentHeight(unreimbursedCount: count, reimbursedCount: 0, isReimbursedCollapsed: true)
    }

    /// 「全部」下已报销单独成组：有已报销时多一条折叠头，展开后再计入那些行。
    public static func invoiceContentHeight(
        unreimbursedCount: Int,
        reimbursedCount: Int = 0,
        isReimbursedCollapsed: Bool = true
    ) -> CGFloat {
        let unc = max(0, unreimbursedCount)
        let re = max(0, reimbursedCount)
        if unc == 0 && re == 0 {
            return sectionDividerHeight + contentInset + invoiceChromeHeight + invoiceEmptyContentHeight
        }
        var body = CGFloat(unc) * invoiceRowHeight
        if re > 0 {
            body += invoiceReimbursedHeaderHeight
            if !isReimbursedCollapsed {
                body += CGFloat(re) * invoiceRowHeight
            }
        }
        return sectionDividerHeight + contentInset + invoiceChromeHeight + body
    }

    /// 窗口高度 = 标题栏 + 内容，并夹在 [下限, 屏幕可用高 - 60] 之间。
    ///
    /// - parameter minimumHeight: **用户设置的下限**（全局偏好「分区最小高度」）。
    ///   省略时退回内置基准 `minHeight`。
    ///
    /// ⚠️ 内外两个下限是分开的：`minHeight` 是渲染上的物理底线（再矮内容就画不下了），
    /// `minimumHeight` 是用户偏好。用户可以把下限抬高到 400，但压不到 100 ——
    /// 夹取时取两者**较大值**，因此「最小高度」只能往上收紧，不会把窗口压坏。
    public static func windowHeight(contentHeight: CGFloat,
                                    visibleScreenHeight: CGFloat,
                                    minimumHeight: CGFloat = PartitionMetrics.minHeight) -> CGFloat {
        let floorH = max(minHeight, minimumHeight)
        return min(max(headerHeight + contentHeight, floorH), max(floorH, visibleScreenHeight - 60))
    }
}

/// 对齐排版的坐标解算。
///
/// 拆出来的理由：这是项目的核心逻辑，且**历史上出过两次坐标类回归**
/// （排版基准不一致、程序性移动被拖动吸附改写），必须有可断言、可回归的纯函数。
/// 本类型不接触窗口、不读写配置 —— 输入「条目 + 尺寸 + 屏幕」，输出「坐标」。
public enum LayoutEngine {

    public struct Placement: Equatable {
        public let id: String
        public let x: Double
        public let y: Double
        public let width: Double
        public let height: Double

        public init(id: String, x: Double, y: Double, width: Double, height: Double) {
            self.id = id
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }

    /// 分区底部保留的安全边距
    public static let bottomInset: Double = 40
    /// 折叠分区在纵向布局里的占位高度（= 标题栏）
    public static let collapsedHeight: Double = 40
    /// 高度未知时的兜底值
    public static let fallbackHeight: Double = 200
    /// 纵向布局的最小可用高度
    public static let minAvailHeight: Double = 200

    /// 单列宽度 = 该列**最宽**的分区；若最宽值非正（宽度缺失或被写成 0）则用默认宽兜底。
    ///
    /// ⚠️ **三端必须同此规则**。mac 原写法是 `max() ?? defaultWidth`（只在集合为空时兜底），
    /// 于是「分区宽度被写成 0」时 mac 得到 0、Windows / Electron 得到默认宽 —— 同一份配置
    /// 在两端会算出不同的列 X。真实窗口宽度不会是 0，属边角情况，但跨端必须收敛。
    private static func columnWidth<C: Collection>(
        _ ids: C, width: (String) -> Double, defaultWidth: Double
    ) -> Double where C.Element == String {
        let widest = ids.map(width).max() ?? 0
        return widest > 0 ? widest : defaultWidth
    }

    /// 列数策略 —— 三种「列式」对齐模式共用同一段排布，只在列数上分道扬镳。
    public enum ColumnCountMode {
        /// 尽量多列：列数取 `maxColumns` 与分区数的小者，再用可用宽度夹一次。
        /// 「顶部横向排序」用 —— 整体最紧凑、最矮。
        case atMost(Int)
        /// 不指定列数：分组时逐列 first-fit 填满，塞不下的留给下一列。
        /// 「左侧 / 右侧对齐」用 —— 列更少、每列更长，是几条纵向长列。
        ///
        /// ⚠️ 名字里的 "minimum" 指的是「以「填满」为唯一目标」，**不是**「列数尽量少」：
        /// first-fit 的列数可能比 `minimumFeasibleColumnCount` 少，因为后者算的是
        /// **保序连续**分组下的最少列数，而 first-fit 允许跨过塞不下的条目。
        case minimumFeasible
    }

    /// 列高的**方向** —— 只在 DP 内部做**并列取舍**（极差并列时沿哪个方向摆更好看）。
    ///
    /// ⚠️ 它**不参与「哪一侧最高」的判定**：那件事由「各列按列高降序摆开」
    /// （`columnPlacements` 的 `sortColumnsByHeight`）**恒等保证**，
    /// 「顶部横向排序」的方向只决定整块贴左还是贴右（`fromRight`）。
    /// 历史教训：曾让方向参与分组（两方向各解一次 DP），结果两个方向不再是镜像 ——
    /// 见 `sortColumnsByHeight` 的注释。
    ///
    /// ⚠️⚠️ **`left` / `right` 必须都用 `.nonIncreasing`，绝不能给 `right` 传 `.nonDecreasing`。**
    /// 直觉上「right 的列高自左向右是递增的，似乎该用 `.nonDecreasing`」—— 但这是错的：
    /// `left` 与 `right` 拿到的是**同一条序列**（见 AppDelegate 的读序），`order` 一旦不同，
    /// 同一个 DP 在「极差并列」时就会替两边挑出**不同的分组**，镜像当场失效。
    /// 也就是说：**「right 看起来是递增」是镜像的果，不是该传的方向**。
    public enum ColumnHeightOrder {
        /// 自左向右**非递增**：左侧最高，向右依次递减或相等。对应「从左到右」。
        case nonIncreasing
        /// 自左向右**非递减**：右侧最高，向左依次递减或相等。对应「从右到左」。
        case nonDecreasing

        /// 从「上一列高度」到「本列高度」这一步的**违例量**（逆着方向的那一段）。
        /// 相邻两列相等时恒为 0 —— 「递减**或相等**」里的「相等」是允许的。
        func violation(from prev: Double, to cur: Double) -> Double {
            switch self {
            case .nonIncreasing: return max(0, cur - prev)
            case .nonDecreasing: return max(0, prev - cur)
            }
        }
    }

    /// 各列高度 = 列内条目高度之和 + 组内间隔（`(条数 − 1) × gap`）。
    public static func columnHeights(
        groups: [[Int]], heights: [Double], gap: Double
    ) -> [Double] {
        groups.map { g in
            g.reduce(0.0) { $0 + heights[$1] } + Double(max(0, g.count - 1)) * gap
        }
    }

    /// 列式排布（`left` / `right` / `top` 共用）。
    ///
    /// ⚠️ `left` / `right` 必须按**列优先读序**传入 `ids`（先一列自上而下、再下一列），
    /// 而且两者必须拿到**同一条序列** —— 这是「互为镜像」的前提：
    /// 分组只取决于序列；序列相同 ⇒ 分组相同 ⇒ `fromRight` 的结果就是 `false` 的
    /// **严格几何镜像**（列宽不相等时也成立，因为列坐标本身就是镜像算出来的）。
    ///
    /// 分组用**保序连续分组 DP**，目标键固定为「极差 → 方向违例 → 平方和」。
    ///
    /// ⚠️ **方向（`ColumnHeightOrder`）绝不在这里参与分组**：读序由「当前布局贴哪一边」
    /// 推出、而 `fromRight` 同时决定「第一组放哪边」，一旦方向也参与分组，
    /// 两个方向就不再互为镜像、来回切还会互相污染。
    ///
    /// - Parameters:
    ///   - fromRight: true 时整块贴右边，且**第一组放在最右**。
    ///   - columns: 列数策略。
    ///     `.minimumFeasible` = 每列都不超过可用高度的**最少**列数；
    ///     `.atMost(n)` = 尽量取 n 列，**但若 n 列在高度上装不下会向上加列**（详见分支内注释），
    ///     再按实际分组结果逐级验证宽度往下减 —— 两种模式都**不会让列高超出屏幕**。
    ///   - sortColumnsByHeight: 是否把各列**按列高降序重排**。
    ///     仅「顶部横向排序」(top) 传 true；`left` / `right` 自 2026-10-12 起传 false，
    ///     因为它们要的是「列序 = 填充顺序」，重排会破坏该语义 —— 见下方注释。
    public static func columnPlacements(
        ids: [String],
        effectiveHeight: (String) -> Double,
        width: (String) -> Double,
        height: (String) -> Double,
        screenWidth: Double,
        screenHeight: Double,
        top: Double,
        defaultWidth: Double,
        fromRight: Bool,
        columns: ColumnCountMode,
        sortColumnsByHeight: Bool = false,
        bottomInset: Double = LayoutEngine.bottomInset
    ) -> [Placement] {
        guard !ids.isEmpty else { return [] }
        let margin = Double(Layout.margin)
        let gap = Double(Layout.gap)
        let heights = ids.map { effectiveHeight($0) }
        let availH = max(minAvailHeight, screenHeight - top - bottomInset)

        // 1. 定列数，并按该列数做一次分组
        //    `groups` 是「每列包含哪些下标」，**不要求连续** —— left / right 的 first-fit
        //    必须能跳过塞不下的矮条目，连续区间表达不了（见 `firstFitColumnGroups`）。
        var groups: [[Int]] = [Array(0 ..< ids.count)]
        switch columns {
        case .atMost(let limit):
            // ⚠️ 「尽量多列」与「每列不超出屏幕」可能冲突，而两者的对策方向**相反**：
            // 列越多每列越矮 —— 所以**高度超了要加列，宽度超了才减列**。
            // 于是先把目标列数用「高度可行所需的最少列数」顶上去，再按宽度逐级往下减，
            // 但**不减到该下界以下**（否则刚才压下去的高度又会冒出来）。
            let target = max(1, min(ids.count, max(1, limit)))
            let minCols = minimumFeasibleColumnCount(
                heights: heights, gap: gap, maxGroupHeight: availH)
            var numCols = min(ids.count, max(target, minCols))
            let availW = screenWidth - 2 * margin
            while true {
                let candidate = balancedColumnRanges(
                    heights: heights, columns: numCols, gap: gap, maxGroupHeight: availH)
                // ⚠️ 必须用**实际分组结果**逐级验证总宽：均衡分组打乱了「哪些分区同列」，
                // `idx % numCols` 那类估算不再成立。
                let totalW = candidate.reduce(0.0) {
                    $0 + columnWidth($1.map { ids[$0] }, width: width, defaultWidth: defaultWidth) + gap
                }
                groups = candidate.map { Array($0) }
                if totalW - gap <= availW || numCols <= minCols { break }
                numCols -= 1
            }
        case .minimumFeasible:
            // 「左侧 / 右侧纵向对齐」= **逐列填满**（first-fit）：
            // 从最靠边那列开始，把**所有**还塞得下的分区按配置顺序放进去，
            // 直到「剩下的每一条都塞不下」才开新列。塞不下的**留在原地等下一列**。
            //
            // ⚠️ **必须是 first-fit 而不是 next-fit**（2026-10-12 用户反馈修正）：
            // next-fit 一遇到塞不下就立刻换列，于是「后面那些更矮的、本来塞得下的分区」
            // 被白白留给下一列 —— 用户真实配置（675/388/240、可用高 964）下
            // next-fit 给出第一列 `[675]`、第二列 `[388,240]`，而正确答案应是
            // 第一列 `[675,240]`（675+16+240 = 931）、第二列 `[388]`。
            // 这也解释了「把随手便签高度调小之后 work 就能排过去」：
            // 高度一小 next-fit 恰好装得下，于是掩盖了「不会跳过」这个缺陷。
            //
            // 副作用（正向）：列数**不增反减**、每列更满。12 分区实测由 5 列
            // [716,932,782,692,240] 收敛到 4 列 [932,912,812,722]。
            //
            // ⚠️ 列内仍按**配置顺序**自上而下摆，且 `groups[c]` 里下标递增 ——
            // 「填满优先」不等于「打乱顺序」。调用方传 `sortColumnsByHeight: false`，
            // 列序即填充顺序（见 `alignPlacements` 的 left 分支注释）。
            groups = firstFitColumnGroups(
                heights: heights, gap: gap, maxGroupHeight: availH)
        }

        // 1.5 「顶部横向排序」：把各列**按列高降序**摆开
        //
        // 这是让「左侧最高，向右依次递减或相等」**恒成立**的唯一办法：
        // 保序分组得到的列高沿读序并不单调 —— 真实配置实测（7 分区 / 5 列）
        // 各列是 316 / 316 / 480 / 428 / 610，第 3、4 列是**上凸**的（480 排在 428 左边）。
        // 按高矮排开后就是严格阶梯 610 / 480 / 428 / 316 / 316。
        //
        // ⚠️ 为什么不能靠「让方向参与分组」来代替：试过 —— 两方向各解一次 DP，
        // 结果两个方向**不再互为镜像**（同一批分区被切成了不同的两组），
        // 而镜像正是用户明确要求保住的（见 README「镜像与单侧最高」）。
        //
        // ⚠️⚠️ 打开后**列序不再等于读序**，因此调用方**必须**传入与布局无关的稳定序列
        // （`top` 传配置顺序）。否则「排完→ 按贴边读回 → 再分组」读到的已经是另一条序列，
        // 分组随之漂移，连点会越排越歪 —— 实测（7 分区 / 3 列）会一路漂成
        // 1054/646/482 → 978/776/428 → 1220/482/480 …
        if sortColumnsByHeight {
            let groupH = columnHeights(groups: groups, heights: heights, gap: gap)
            groups = groups.enumerated()
                .sorted { a, b in
                    // 并列时保持原读序 —— 保证结果稳定（不依赖排序算法是否稳定）
                    groupH[a.offset] != groupH[b.offset]
                        ? groupH[a.offset] > groupH[b.offset]
                        : a.offset < b.offset
                }
                .map(\.element)
        }

        // 2. 落位
        return placeColumns(
            groups: groups, ids: ids, effectiveHeight: effectiveHeight,
            width: width, height: height, fromRight: fromRight,
            screenWidth: screenWidth, top: top, defaultWidth: defaultWidth)
    }

    /// 给定**分组**与**落位方向**，算出每个分区的坐标（列 X + 列内自上而下的 Y）。
    ///
    /// 「同一套分组 + 只把 `fromRight` 取反」得到的必然是**严格几何镜像**：
    /// 列坐标本身就是镜像算出来的（`colX[0]` 贴另一侧的 margin，随后逐列反向累加），
    /// 列宽也只取决于分组，与方向无关。
    private static func placeColumns(
        groups: [[Int]],
        ids: [String],
        effectiveHeight: (String) -> Double,
        width: (String) -> Double,
        height: (String) -> Double,
        fromRight: Bool,
        screenWidth: Double,
        top: Double,
        defaultWidth: Double
    ) -> [Placement] {
        let margin = Double(Layout.margin)
        let gap = Double(Layout.gap)
        guard !groups.isEmpty else { return [] }

        // 列 X：取该列最宽的分区，保证同列边缘严格对齐
        let colWidths = groups.map {
            columnWidth($0.map { ids[$0] }, width: width, defaultWidth: defaultWidth)
        }
        var colX = [Double](repeating: margin, count: groups.count)
        if fromRight {
            colX[0] = (screenWidth - margin) - colWidths[0]
            for c in 1 ..< groups.count { colX[c] = colX[c - 1] - gap - colWidths[c] }
        } else {
            for c in 1 ..< groups.count { colX[c] = colX[c - 1] + colWidths[c - 1] + gap }
        }

        // 逐列自上而下摆放，每列都从 top 起（顶部对齐）
        var result: [Placement] = []
        for (c, g) in groups.enumerated() {
            var curY = top
            for i in g {
                let id = ids[i]
                let w = width(id)
                let x = fromRight ? colX[c] + (colWidths[c] - w) : colX[c]
                result.append(Placement(id: id, x: x, y: curY, width: w, height: height(id)))
                curY += effectiveHeight(id) + gap
            }
        }
        return result
    }

    /// 把 `heights` 切成 `columns` 个**连续**分组（保序）。目标按字典序，三键固定为：
    /// ①「最高列 − 最矮列」最小 → ② 方向违例最小 → ③ 平方和最小。
    /// 即「各列尽量等高」第一位，方向只在**极差并列时**取舍。
    ///
    /// 「违例」= 相邻两列中**逆着方向**的那一段高度差之和（见 `ColumnHeightOrder.violation`）。
    /// 它与极差同量纲（都是点），所以「违例」作第二键不会失真。
    ///
    /// ⚠️ **没有「违例优先」这一档，是有意为之**：曾有一档把违例提到第一键，
    /// 但它需要**两个方向各解一次 DP**，于是同一批分区被切成两套不同的
    /// 分组 —— 两个方向**不再互为镜像**，而镜像正是用户明确要求保住的。
    /// 「左侧最高、向右递减或相等」现在由**落位时按列高降序摆开**恒等保证
    /// （见 `columnPlacements` 的 `sortColumnsByHeight`），不需要方向参与分组。
    ///
    /// **为什么用 DP 而不是贪心**：贪心（「累计超过可用高度就换列」）在单条高度
    /// 远大于均值时会**过早换列**，把余量丢给后面的列。实测 10 条等高短分区、
    /// 可用高 1060：贪心给出 912 / 216（极差 696），DP 给出 564 / 564（极差 0）。
    ///
    /// **状态为什么带上「本组起点」**：违例与极差都要知道**上一列**的高度，
    /// 而上一列的高度由它的起止下标决定，塞不进 `(列数, 已用条数)` 这个二元状态。
    /// 于是状态取 `(列数, 本组起点, 本组终点)`，代价 O(k·n³) ——
    /// 分区数是几十的量级、只在点击对齐时跑一次，可忽略。
    ///
    /// - Parameters:
    ///   - maxGroupHeight: 单列高度上限（`.infinity` = 不限）。单条本身就超高时放行，
    ///     否则会有分区永远排不进去。
    ///   - order: 列高沿读序应当满足的单调方向 —— 只在极差并列时取舍。
    public static func balancedColumnRanges(
        heights: [Double],
        columns: Int,
        gap: Double,
        maxGroupHeight: Double = .infinity,
        order: ColumnHeightOrder = .nonIncreasing
    ) -> [Range<Int>] {
        let n = heights.count
        guard n > 0 else { return [] }
        let k = max(1, min(columns, n))
        if k == 1 { return [0 ..< n] }
        if k == n { return (0 ..< n).map { $0 ..< ($0 + 1) } }

        // 前缀和：分组 [i, j) 的高度 = Σh + (条数 − 1) × gap
        var prefix = [Double](repeating: 0, count: n + 1)
        for i in 0 ..< n { prefix[i + 1] = prefix[i] + heights[i] }
        func groupHeight(_ i: Int, _ j: Int) -> Double {
            prefix[j] - prefix[i] + Double(j - i - 1) * gap
        }
        func feasible(_ i: Int, _ j: Int) -> Bool {
            j - i == 1 || groupHeight(i, j) <= maxGroupHeight + 1e-9
        }

        let inf = Double.infinity
        let side = n + 2
        func slot(_ c: Int, _ s: Int, _ e: Int) -> Int { (c * side + s) * side + e }
        let slots = (k + 2) * side * side

        /// 三键固定为（极差, 方向违例, 平方和），比较一律走元组的字典序。
        func key(maxH: Double, minH: Double, viol: Double, sq: Double) -> (Double, Double, Double) {
            (maxH - minH, viol, sq)
        }
        var bestMax = [Double](repeating: inf, count: slots)
        var bestMin = [Double](repeating: inf, count: slots)
        var bestViol = [Double](repeating: inf, count: slots)
        var bestSq = [Double](repeating: inf, count: slots)
        var prevStart = [Int](repeating: -1, count: slots)

        // 1 组：整段 [0, e)
        for e in 1 ... n where feasible(0, e) {
            let g = groupHeight(0, e)
            let sl = slot(1, 0, e)
            bestMax[sl] = g; bestMin[sl] = g
            bestViol[sl] = 0; bestSq[sl] = g * g; prevStart[sl] = -1
        }

        if k > 1 {
            for c in 2 ... k {
                for s in (c - 1) ..< n {
                    // 后面还要放 k − c 组，本组终点有上限
                    let lastEnd = n - (k - c)
                    guard s + 1 <= lastEnd else { continue }
                    for e in (s + 1) ... lastEnd where feasible(s, e) {
                        let g = groupHeight(s, e)
                        var chosen = -1
                        var best: (Double, Double, Double) = (inf, inf, inf)
                        for ps in (c - 2) ..< s {
                            let prev = slot(c - 1, ps, s)
                            guard bestMax[prev] < inf else { continue }
                            let viol = bestViol[prev]
                                + order.violation(from: groupHeight(ps, s), to: g)
                            let cand = key(maxH: max(bestMax[prev], g),
                                           minH: min(bestMin[prev], g),
                                           viol: viol,
                                           sq: bestSq[prev] + g * g)
                            if cand < best { best = cand; chosen = ps }
                        }
                        guard chosen >= 0 else { continue }
                        let prev = slot(c - 1, chosen, s)
                        let sl = slot(c, s, e)
                        bestMax[sl] = max(bestMax[prev], g)
                        bestMin[sl] = min(bestMin[prev], g)
                        bestViol[sl] = bestViol[prev]
                            + order.violation(from: groupHeight(chosen, s), to: g)
                        bestSq[sl] = bestSq[prev] + g * g
                        prevStart[sl] = chosen
                    }
                }
            }
        }

        // 收尾：最后一组覆盖 [s, n)
        var bestStart = -1
        var bestKey: (Double, Double, Double) = (inf, inf, inf)
        for s in (k - 1) ..< n {
            let sl = slot(k, s, n)
            guard bestMax[sl] < inf else { continue }
            let cand = key(maxH: bestMax[sl], minH: bestMin[sl],
                           viol: bestViol[sl], sq: bestSq[sl])
            if cand < bestKey { bestKey = cand; bestStart = s }
        }
        guard bestStart >= 0 else { return [0 ..< n] }

        // 回溯出各分组的下标区间
        var ranges: [Range<Int>] = []
        var end = n
        var start = bestStart
        var c = k
        while c >= 1 {
            ranges.append(start ..< end)
            let ps = prevStart[slot(c, start, end)]
            end = start
            start = ps >= 0 ? ps : 0
            c -= 1
        }
        return ranges.reversed()
    }

    /// 「每一列高度都不超过 `maxGroupHeight`」所需的**保序**最少列数。
    ///
    /// 贪心即最优：尽量往当前列塞，塞不下才换列，得到的列数一定最少
    /// （往前面的列多塞只可能减少后续列数）。单条本身超高时它自己独占一列。
    ///
    /// ⚠️ 这是**保序**（连续区间）分组下的最少列数，只被「顶部横向排序」当作高度下限用。
    /// `left` / `right` 走的是 `firstFitColumnGroups`，**允许跨过塞不下的条目**去捡后面更矮的，
    /// 因此实际列数可能**少于**本函数返回值 —— 那不是 bug，是 first-fit 装得更满。
    public static func minimumFeasibleColumnCount(
        heights: [Double], gap: Double, maxGroupHeight: Double
    ) -> Int {
        guard !heights.isEmpty else { return 0 }
        var cols = 1
        var cur: Double = 0
        for h in heights {
            let add = cur == 0 ? h : h + gap
            if cur > 0 && cur + add > maxGroupHeight + 1e-9 {
                cols += 1
                cur = h
            } else {
                cur += add
            }
        }
        return cols
    }

    /// 「逐列填满」的 **first-fit** 分组（`left` / `right` 用）。
    ///
    /// 规则：从最靠边那列开始，按配置顺序把**所有还塞得下的**分区都放进去
    /// （塞得下就放、塞不下就跳过、留给下一列），直到「剩下的每一条都塞不下」才开新列。
    /// 组内下标**递增**（列内视觉顺序 = 配置顺序）。
    ///
    /// ⚠️⚠️ **为什么必须是 first-fit 而不是 next-fit**（2026-10-12 用户反馈修正）：
    /// next-fit（遇到塞不下立刻换列）会把「后面那些更矮的、本来塞得下的分区」白白留给下一列。
    /// 用户真实配置（675 / 388 / 240，可用高 964）：
    /// - next-fit：`675+16+388 = 1079 > 964` → 立刻换列 ⇒ 第一列 `[675]`、第二列 `[388,240]`；
    /// - first-fit：跳过 388、把 240 拉进来 ⇒ `675+16+240 = 931 ≤ 964`
    ///   ⇒ **第一列 `[675,240]`、第二列 `[388]`** —— 这才是「优先填满」的正解。
    ///
    /// 连带好处：列数**不增反减**、每列更满。12 条分区实测由 5 列
    /// [716, 932, 782, 692, 240] 收敛到 4 列 [932, 912, 812, 722]。
    ///
    /// - 单条本身超高时它自己独占一列（新一轮的第一条无条件加入，不会被判成超界）。
    /// - 复杂度 O(n²)：分区数是几十的量级、只在点击对齐时跑一次，可忽略。
    public static func firstFitColumnGroups(
        heights: [Double], gap: Double, maxGroupHeight: Double
    ) -> [[Int]] {
        guard !heights.isEmpty else { return [] }
        var groups: [[Int]] = []
        var remaining = Array(heights.indices)      // 尚未归列的下标，恒保持升序
        while !remaining.isEmpty {
            var group: [Int] = []
            var cur: Double = 0
            var i = 0
            while i < remaining.count {
                let idx = remaining[i]
                let h = heights[idx]
                // ⚠️ 判「本列是否为空」用 `group.isEmpty` 而不是 `cur == 0`：
                // 高度为 0 的分区会让 cur 停在 0，后者会把后续多条误判成「放得下」而漏加 gap。
                let add = group.isEmpty ? h : h + gap
                if group.isEmpty || cur + add <= maxGroupHeight + 1e-9 {
                    group.append(idx)
                    cur += add
                    remaining.remove(at: i)            // 装下了 ⇒ 继续看下一条（不 i += 1）
                } else {
                    i += 1                             // 塞不下 ⇒ 留给后面的列
                }
            }
            groups.append(group)
        }
        return groups
    }

// MARK: - 拖动吸附

    /// 吸附阈值（点）：距目标边缘 16pt 以内即贴合
    public static let snapThreshold: Double = 16

    /// 拖动吸附的坐标解算。
    /// - 先贴身屏幕四边的 margin；
    /// - 再对其他分区的四条边做对齐（含 gap 间隔吸附）。
    /// - **所有入参必须是同一个坐标系**（屏幕相对、左上原点）。
    ///   历史上此处自身用屏幕相对坐标、相邻分区用 AppKit 全局坐标，
    ///   在非原点屏（如外接屏 origin = (1680, -30)）上相差一个屏幕原点偏移，
    ///   导致外接屏上的分区吸附不到相邻分区。
    /// 返回吸附后的左上原点坐标。
    public static func snappedPosition(
        x: Double, y: Double, w: Double, h: Double,
        screenWidth: Double, screenHeight: Double,
        others: [(x: Double, y: Double, w: Double, h: Double)],
        topMargin: Double? = nil
    ) -> (x: Double, y: Double) {
        let margin = Double(Layout.margin)
        let gap = Double(Layout.gap)
        let t = snapThreshold
        var nx = x, ny = y

        let effectiveTop = topMargin ?? margin

        // 屏幕边缘
        if abs(x - margin) <= t { nx = margin }
        else if abs(x + w - (screenWidth - margin)) <= t { nx = screenWidth - margin - w }
        if abs(y - effectiveTop) <= t { ny = effectiveTop }
        else if abs(y + h - (screenHeight - margin)) <= t { ny = screenHeight - margin - h }

        // 相邻分区（左右相邻、上下堆叠、边缘对齐与无缝贴靠）
        for o in others {
            // 水平吸附
            if abs(x - o.x) <= t { nx = o.x }                                    // 左对齐
            else if abs(x + w - (o.x - gap)) <= t { nx = o.x - w - gap }         // 置于其左（标准间距）
            else if abs(x + w - o.x) <= t { nx = o.x - w }                       // 置于其左（无缝贴合）
            else if abs(x - (o.x + o.w + gap)) <= t { nx = o.x + o.w + gap }     // 置于其右（标准间距）
            else if abs(x - (o.x + o.w)) <= t { nx = o.x + o.w }                 // 置于其右（无缝贴合）
            else if abs(x + w - (o.x + o.w)) <= t { nx = o.x + o.w - w }         // 右对齐

            // 垂直吸附
            if abs(y - o.y) <= t { ny = o.y }                                    // 顶对齐
            else if abs(y + h - (o.y - gap)) <= t { ny = o.y - h - gap }         // 置于其上（标准间距）
            else if abs(y + h - o.y) <= t { ny = o.y - h }                       // 置于其上（无缝贴合）
            else if abs(y - (o.y + o.h + gap)) <= t { ny = o.y + o.h + gap }     // 置于其下（标准间距）
            else if abs(y - (o.y + o.h)) <= t { ny = o.y + o.h }                 // 置于其下（无缝贴合）
            else if abs(y + h - (o.y + o.h)) <= t { ny = o.y + o.h - h }         // 底对齐
        }

        return (nx, ny)
    }

    /// 把分区拉回可见区域，同时尽量保住它和正上方分区之间的 `Layout.gap`。
    ///
    /// 底部本来要留一截边距。贴底的最后一个分区若为了这截边距被上移，
    /// 会把和上一个分区的间距挤掉——启动时 `ensurePartitionsInBounds` 只做越界纠正，
    /// 却会把已经排好的 16 点间距收成几个点。窗口按标准间距仍然完整落在可见区域内时，
    /// 放弃底部边距、保住间距。窗口本身已经超出可见区域、间距又放不下时，仍然上移。
    ///
    /// 屏幕中部用户故意贴紧的分区不在此列：只有顶边已经压到（或越过）底部边距线时才介入。
    ///
    /// 坐标系与 `snappedPosition` 相同：屏幕相对、左上原点。`others` 只传同一块屏上的分区。
    public static func positionKeepingGap(
        x: Double, y: Double, w: Double, h: Double,
        visibleWidth: Double, visibleHeight: Double,
        top: Double,
        others: [(x: Double, y: Double, w: Double, h: Double)],
        sideMargin: Double? = nil,
        bottomMargin: Double? = nil
    ) -> (x: Double, y: Double) {
        let side = sideMargin ?? Double(Layout.margin)
        let bottom = bottomMargin ?? Double(Layout.gap)
        let gap = Double(Layout.gap)

        let minX = side
        let maxX = visibleWidth - w - side
        let nx = min(max(x, minX), max(minX, maxX))

        let minY = top
        let softMaxY = visibleHeight - h - bottom
        let hardMaxY = visibleHeight - h
        let yLimit = max(minY, softMaxY)

        // 正上方、水平范围有重叠的分区：底边再加一个标准间距，就是本分区不该越过的上沿。
        var gapFloor = minY
        for o in others {
            let overlapsX = nx < o.x + o.w && o.x < nx + w
            guard overlapsX, o.y < y else { continue }
            let oBottom = o.y + o.h
            guard oBottom <= y + max(h, 0) else { continue }
            gapFloor = max(gapFloor, oBottom + gap)
        }

        var ny = min(max(y, minY), yLimit)
        // 顶边已经贴着（或越过）底部边距线：上移会吃掉间距，而按间距摆放仍完整落在可见区内。
        let pressedToBottom = y > yLimit + 0.5 || abs(y - yLimit) <= 0.5
        if pressedToBottom, ny < gapFloor, gapFloor <= max(minY, hardMaxY) {
            ny = gapFloor
        }
        return (nx, ny)
    }

    /// 自适应高度后的 y：**只有显示高度真的变了才夹回屏幕**。
    ///
    /// 内容高度被最小高度顶住、算出来和当前一样时，双击底边不该产生任何位移 ——
    /// 旧实现无条件 `min(y, visibleBottom - h - gap)`，把原本贴着 Dock 的分区
    /// 悄悄抬上去，用户看到的是「点自适应高度没变，窗口倒上移了」。
    public static func adaptiveY(
        currentY: Double,
        currentDisplayHeight: Double,
        newDisplayHeight: Double,
        top: Double,
        visibleBottom: Double,
        bottomGap: Double = Double(Layout.gap)
    ) -> Double {
        guard abs(newDisplayHeight - currentDisplayHeight) > 0.5 else { return currentY }
        let maxY = visibleBottom - newDisplayHeight - bottomGap
        return min(currentY, max(top + 24, maxY))
    }

    /// 越界纠正用的分区框（屏幕相对、左上原点）。`h` 传展示高度（折叠分区用顶栏高）。
    public struct Box: Equatable, Sendable {
        public var x: Double
        public var y: Double
        public var w: Double
        public var h: Double

        public init(x: Double, y: Double, w: Double, h: Double) {
            self.x = x
            self.y = y
            self.w = w
            self.h = h
        }
    }

    /// 顶栏显隐时分区 y 的一致平移：把 `y` 移动 `delta`，再夹进新边距下的可用带。
    ///
    /// 与 `positionKeepingGap` 的区别是**刻意不带 gapFloor**：那里要保住「正上方分区」
    /// 的间距，于是贴底的高分区会被单独上移、其余不动 —— 顶栏显隐时这会表现为
    /// 「只有最高的那个分区动」。本函数是整屏一致位移，所有分区平移同一个 delta，
    /// 保持用户摆好的相对布局。
    ///
    /// 夹取口径与 `positionKeepingGap` 的纵向部分一致：上界 `top` 即新的顶部边距
    /// （隐藏态 = 顶部边界 + 原间隔），下界留 `margin` 给底部。
    public static func topBarShift(
        y: Double, delta: Double, top: Double,
        visibleHeight: Double, h: Double,
        margin: Double = Double(Layout.margin)
    ) -> Double {
        let maxY = max(top, visibleHeight - h - margin)
        return min(max(y + delta, top), maxY)
    }

    // MARK: - 对齐编排（读序 → 分派）

    /// 一次对齐的输入项 —— 由调用方（`AppDelegate` / 跨端对拍工具）从配置或窗口状态读出。
    ///
    /// 本层**刻意不碰 AppKit 与 Config**：把这段抽出来的唯一目的，是让「读序 → 分派」
    /// 也能被单测与跨端对拍覆盖。它原先写在 `AppDelegate` 里，而 executable target
    /// **无法**被 testTarget 导入 —— 等于这段逻辑永远测不到，只能靠肉眼看窗口。
    public struct AlignItem {
        public let id: String
        public let x: Double
        public let y: Double
        public let width: Double
        public let height: Double
        public let isCollapsed: Bool
        /// 配置顺序 —— `top` 的固定读序来源（稳定、与当前布局无关）
        public let index: Int

        public init(id: String, x: Double, y: Double, width: Double, height: Double,
                    isCollapsed: Bool, index: Int) {
            self.id = id
            self.x = x
            self.y = y
            self.width = width
            self.height = height
            self.isCollapsed = isCollapsed
            self.index = index
        }
    }

    /// 对齐编排：`top` / `left` / `right` 的**读序判定 + 排布分派**。
    ///
    /// 只算位置（x / y），不改宽高。与 `columnPlacements` 的分工是：
    /// 这里决定「按什么顺序读、交给哪个排布器」，那边负责「给定序列怎么落位」。
    ///
    /// - Parameters:
    ///   - topHeightOrder: `"leftToRight"` = 整块贴左，`"rightToLeft"` = 整块贴右。
    ///
    /// - 读序：**三个模式一律读配置顺序**（`$0.index`，与当前布局几何无关）。
    /// ⚠️ 读序必须与排布方式匹配，否则重排后取回的序列已经与列交错 → 再点一次就窜位。
    ///
    /// ⚠️⚠️ 历史包袱（2026-10-11 前）：`left` / `right` 曾按「当前布局贴哪一边」从几何反推
    /// 读序（列优先、从贴边那侧读起），`top` 则固定读配置顺序。现在三者统一读配置顺序 ——
    /// 因为 left / right 也加入了「按列高降序摆开」，落位后**列的空间顺序不再承载读序信息**，
    /// 再按几何读回来就是另一条序列，连点会越排越歪（与 `top` 当年遇到的是同一个坑：
    /// 7 分区 / 3 列会一路漂成 1054/646/482 → 978/776/428 → 1220/482/480 …）。
    /// 代价：手动拖动造成的视觉顺序不再影响分组 —— 这正是「不被上一次排布牵着走」的代价，
    /// 也是 `top` 早就接受过的代价。换来的是连点幂等，且 left / right 天然同源（互为镜像）。
    /// 排列模式归一化：未知 / 已下线的模式一律回退到 `top`。
    ///
    /// 曾经的第四种模式 `"grid"`（行优先网格平铺）已下线 —— 它与 `top` 的排布差异极小
    /// （都贴顶、都按列均分），却要多维护一套分支。老配置里存着的 `"grid"`
    /// 必须在这里翻译成 `top`：否则它会掉进「非 top」的读序分支（按几何位置排序），
    /// 与真正走 top 分支的三端结果不一致，重排后位置会漂。
    ///
    /// ⚠️ mac / Windows / crosscheck Python 三端都必须做同样的归一化。
    public static func normalizedAlignMode(_ mode: String) -> String {
        // ⚠️ **必须小写化**再比对：Windows 的 `NormalizeAlignMode` 与 crosscheck Python
        // 都做了 `ToLowerInvariant` / `.lower()`。这里若只做大小写敏感比对，
        // 脏值（`LEFT` / `Right`）就会在 Swift 端回退成 top、另两端保留原模式 ——
        // 正是本文件注释里反复警告的「三端口径分叉」，会在连点重排后表现为位置漂移。
        let lower = mode.lowercased()
        switch lower {
        case "top", "left", "right": return lower
        default: return "top"
        }
    }

    public static func alignPlacements(
        items: [AlignItem],
        mode: String,
        screenWidth: Double,
        screenHeight: Double,
        top: Double,
        maxColumns: Int,
        defaultWidth: Double,
        topHeightOrder: String,
        /// 屏幕底部不可摆放的高度。mac 传入的参数是 `screen.frame.height`（含 Dock），
        /// 必须把 Dock 占用一并算进来，否则会把最后一条排进 Dock，随后被
        /// `constrainFrameRect` 夹上去、配置却没跟着改 ⇒ 实际间距从 16 变成几pt。
        /// Windows 传的是已扣任务栏的 WorkArea，继续用默认的 40 作额外留白。
        bottomInset: Double = LayoutEngine.bottomInset
    ) -> [Placement] {
        // ⚠️ 读序与列数策略都依赖 mode，必须在**入口**就归一化，
        // 否则老配置里残留的模式会走到 else 分支（按几何排读序）而非 top 分支。
        let mode = LayoutEngine.normalizedAlignMode(mode)
        // ⚠️ **三个模式一律按配置顺序读**（`$0.index`），不用几何位置排读序。
        //
        // 历史：`left` / `right` 曾按「当前布局贴哪一边」从几何反推读序（列优先、同列按 Y），
        // 目的是让两向拿到同一条序列以保证镜像。但 2026-10-11 起左/右也做了「按列高降序摆开」
        // （见下方 switch），落位后**列的空间顺序不再是读序** —— 再按几何读回来就是另一条
        // 序列，连点会越排越歪（与 `top` 当年遇到的是同一个坑：3 列的排布会掉成 2 列）。
        // ⇒ 改用配置顺序这个**与布局无关的稳定来源**，连点幂等，且 left / right 天然同源。
        //
        // ⚠️ 代价：手动拖动造成的视觉顺序不再影响 left / right 的分组
        // （这正是「不被上一次排布牵着走」的代价，也是 `top` 早就接受过的代价）。
        var sorted = items
        sorted.sort { $0.index < $1.index }

        let ids = sorted.map { $0.id }
        guard !ids.isEmpty else { return [] }

        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let getEffH: (String) -> Double = { id in
            guard let it = byID[id] else { return fallbackHeight }
            if it.isCollapsed { return collapsedHeight }
            return it.height > 0 ? it.height : fallbackHeight
        }
        let getW: (String) -> Double = { id in
            guard let it = byID[id] else { return defaultWidth }
            return it.width > 0 ? it.width : defaultWidth
        }
        // ⚠️ 这是**原始**高度（可能为 0），不是 getEffH —— 排布器只在 Placement.height 里回传它，
        // 分组与换行一律用 getEffH。与 AppDelegate 原写法逐字一致，别改成 fallbackHeight。
        let heightProvider: (String) -> Double = { byID[$0]?.height ?? fallbackHeight }

        switch mode {
        case "left":
            // 「左侧纵向对齐」= **从左到右依次优先填满每一列**：
            // 第一列把**所有塞得下的**分区按配置顺序放进去（塞不下的跳过、留给下一列），
            // 直到再也塞不下任何一条才开第二列，依此类推 ⇒ **列的左右顺序就是填充顺序**。
            //
            // ⚠️⚠️ 2026-10-12 用户反馈修正（两处）：
            // 1. 此前这里传 `sortColumnsByHeight: true`，把分好的各列**按列高降序重新摆开**。
            //    那保证了「最左列最高」，但**彻底破坏「依次填满」** —— 列序与填充顺序脱钩。
            // 2. 分组本身是 next-fit（遇到塞不下立刻换列），于是「后面那些更矮的、
            //    本来塞得下的分区」被白白留给下一列。真实配置 675/388/240（可用高 964）
            //    实测：第一列只有 `[675]`，而正解是 `[675, 240]`（675+16+240 = 931）。
            //    「把随手便签调矮之后 work 能排过去」正是 next-fit 恰好装得下、
            //    掩盖了这个缺陷。现已改为 first-fit（见 `firstFitColumnGroups`）。
            //
            // ⚠️ 「填满优先」与「列高单调」在数学上**互斥**：贪心把第一列塞到「再也塞不下」，
            // 它的高度未必是最大的。用户明确选择**填满优先**，故这里传 false。
            // 副作用（已知且接受）：列高可能自左向右非单调。若要恢复单调，
            // 只能改回 `sortColumnsByHeight: true`，但那会退回「不依次填满」。
            return columnPlacements(
                ids: ids, effectiveHeight: getEffH, width: getW, height: heightProvider,
                screenWidth: screenWidth, screenHeight: screenHeight,
                top: top, defaultWidth: defaultWidth,
                fromRight: false, columns: .minimumFeasible, sortColumnsByHeight: false,
                bottomInset: bottomInset)
        case "right":
            // ⚠️ 必须与 left 用**同一段**算法、只把 fromRight 打开 ——
            // 这样两者得到的分组与列序完全一致，结果是彼此的**严格几何镜像**。
            // 镜像后 `right` 的阅读方向是自右向左，因此「依次填满」表现为
            // **最右那一列装得最满**，逐列向左推进。
            return columnPlacements(
                ids: ids, effectiveHeight: getEffH, width: getW, height: heightProvider,
                screenWidth: screenWidth, screenHeight: screenHeight,
                top: top, defaultWidth: defaultWidth,
                fromRight: true, columns: .minimumFeasible, sortColumnsByHeight: false,
                bottomInset: bottomInset)
        default:
            // "top"：尽量多列（maxColumns）→ 各列尽量等高（保序 DP）→ **各列按列高降序摆开**。
            //
            // ⚠️ 这里用 `default` 而不是 `case "top"`：**已下线的 "grid"**（行优先网格）
            // 与任何未知模式都会落到这里，老配置里存着的 grid 因此自动回退成 top，
            // 不会排布出空白或崩溃。UI 侧已不再提供 grid 入口。
            //
            // 「横排列高方向」只决定**整块贴哪一侧**：
            //   从左到右 = 贴左（最高的列在最左，向右依次递减或相等）
            //   从右到左 = 贴右（最高的列在最右，向左依次递减或相等）
            //
            // ⚠️ 这样「某侧最高」是**恒等成立**的，不再有「无解」：
            // 列本身已按高矮排好，方向只负责挑哪一侧是「高」的那一侧。
            // 单位是「同一套分组 + 只翻 fromRight」⇒ 两个方向**严格互为几何镜像**。
            // 方向**不参与分组**，否则两向会切出不同的列（见上方读序注释）。
            //
            // ⚠️ 代价：**列的左右顺序不再等于配置顺序**（分组照旧保序，但列按高矮摆放）——
            // 这正是「做到严格阶梯」必须付的代价：真实配置 5 列下
            // 分组列高为 316/316/480/428/610，其中 480 那一组（含序次靠后的两个分区）
            // 必须摆到 428 左边，才能消除上凸。
            return columnPlacements(
                ids: ids, effectiveHeight: getEffH, width: getW, height: heightProvider,
                screenWidth: screenWidth, screenHeight: screenHeight,
                top: top, defaultWidth: defaultWidth,
                fromRight: topHeightOrder == "rightToLeft",
                columns: .atMost(maxColumns),
                sortColumnsByHeight: true,
                bottomInset: bottomInset)
        }
    }
}
