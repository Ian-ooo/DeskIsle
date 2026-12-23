import SwiftUI
import DeskIsleLayout

// MARK: - 分区展示模块的三段式口径：A 顶部工具栏 / B 快捷操作栏 / C 内容展示
//
// 把每个分区窗口看成自上而下固定的三段，而不是「一个随窗口高度伸缩的 VStack」：
//
//   ┌───────────────────────────┐  ← 顶部圆角（恒定，A 的顶边永远在这里）
//   │ A  顶部工具栏               │  40pt，所有分区都有，展开/收缩**始终不动**
//   ├───────────────────────────┤  1pt 分隔线
//   │ B  快捷操作栏               │  映射文件夹 / 代办清单 / 发票归档 / 随手便签都有
//   │ C  分区内容展示             │  随手便签的 B 是字数统计和导出
//   └───────────────────────────┘  ← 底部圆角（跟着当前可见底边走）
//
// 组合规则：
//   - 映射文件夹 (portal) = A + B + C
//   - 代办清单   (todo)   = A + B + C
//   - 随手便签   (notes)  = A + B + C
//
// 关键结构性约束（之前反复出问题的根源都在这里）：
//   1. **A 的几何绝对固定**：不参与任何动画、不读窗口可用高度、不随内容插拔重排。
//      顶部圆角由外层圆角形状的**固定顶边**保证，因此永远不会跳变。
//   2. **B+C 的几何也固定**：按「展开态的确定高度」一次性布局，常驻挂载，
//      既不卸载也不随窗口高度逐帧重算。窗口变高只是把已经画好的 B+C
//      逐渐**揭示**出来（裁切底边下移），窗口变矮只是把下半段裁掉。
//      这一条同时消灭了三类旧问题：内容重排/滑移、卸载重装闪白、SwiftUI
//      动画事务插值布局几何导致的「抖一下再还原」。
//   3. **圆角形状的高度 = 当前窗口可见高度**，且顶部对齐：顶边固定 → 顶部圆角恒定；
//      底边随揭示移动 → 底部圆角始终落在当前最底部可见块上。
//        收缩态（可见高度 = A）：底边正好在 A 底部 → A 底部呈圆角；
//        展开态（可见高度 = A + 分隔线 + B+C）：底边在 C 底部 → C 底部呈圆角；
//        中间态：底边跟着裁切位置平滑下移，圆角一路跟随，不会先方后圆。
//
// 展开/收缩动效因此只有一条：AppKit 窗口高度按 PeekMotion 曲线在
// A（40pt）↔ 展开态总高度之间变化。SwiftUI 侧零动画事务、零布局插值，
// B+C 只是被外层圆角形状逐帧揭示 —— 与随手便签的 NSScrollView
// 「文档尺寸固定、窗口只做揭示」是同一套口径，三种类型自然表现一致。
//
// SwiftUI 侧实现约束（见 PartitionView.swift）：
//   - 根视图用 GeometryReader 当「裁切窗口」：它的尺寸严格等于宿主 proposal（窗口
//     可见高度）。ZStack / VStack 会取子视图的 ideal 尺寸（展开态高度），那样
//     NSHostingView 会把整块内容在 40pt 的 bounds 里居中，折叠态看到的就成了
//     内容中段、圆角也跑到看不见的两端 —— 这是三段式落地时最容易踩的坑；
//   - GeometryReader 的 geo.size.height **只用于外层形状/背景/描边/裁切**，
//     绝不作为内容布局输入；内部 A+分隔线+B+C 用固定 expandedHeight 一次布局，
//     由 ZStack(.topLeading) 钉在左上角，溢出部分交给 clipShape 逐帧揭示；
//   - 全程不加 withAnimation / .transition / .animation：任何 SwiftUI 动画事务
//     都会插值布局几何，与 AppKit 窗口高度动画错拍，出现「抖一下再还原」。
//
// 配套 AppKit 侧约束（见 PartitionPanel.swift）：
//   - 窗口高度动画用 60fps 显式逐帧 setFrame（不用 animator().setFrame 隐式动画）：
//     B+C 常驻挂载时 SwiftUI 布局会打断隐式 frame 动画，实测收起停在 81pt；
//   - NSHostingView.sizingOptions = []，禁止 SwiftUI ideal/min 尺寸反向夹住折叠窗口；
//   - peek 期间稳定顶部锚点 + constrainFrameRect 放行，避免快速 hover 打断时漂移。

/// 三段式分区的公用几何口径。
enum PartitionSections {
    /// A：顶部工具栏高度（与折叠窗口高度、autoFitHeight 的 header 假设同源）。
    static var headerHeight: CGFloat { PartitionMetrics.headerHeight }

    /// A 与 B/C 之间的分隔线。
    static let dividerHeight: CGFloat = 1

    /// 是否存在 B 快捷操作栏。
    /// portal：排序/搜索/新建/刷新/在访达打开；todo：添加输入框 + 筛选栏；
    /// notes：字数统计与导出。
    static func hasQuickBar(type: String) -> Bool {
        type == "portal" || type == "todo" || type == "invoice" || type == "notes"
    }

    /// 该分区由哪几段组成（用于文档/口径核对，渲染由 PartitionView 分派）。
    static func composition(type: String) -> [String] {
        hasQuickBar(type: type) ? ["A", "B", "C"] : ["A", "C"]
    }

    /// B+C 在**展开态**应有的确定高度：整窗高度减去 A 与分隔线。
    /// 这是布局唯一的高度输入，恒定、不随动画变化。
    static func revealHeight(expandedHeight: CGFloat) -> CGFloat {
        max(0, expandedHeight - headerHeight - dividerHeight)
    }

    /// 便捷口径：按分区配置读展开态高度后取 B+C 高度。
    static func revealHeight(partitionID id: String) -> CGFloat {
        let h = AppDelegate.shared?.config.num("height", of: id) ?? 0
        return revealHeight(expandedHeight: CGFloat(h))
    }

    /// 当前窗口高度下，B+C 被揭示出来的高度（仅用于说明/度量，不参与布局）。
    static func revealedHeight(windowHeight: CGFloat) -> CGFloat {
        max(0, windowHeight - headerHeight - dividerHeight)
    }

    /// 遮挡卡片顶部留白：**固定常量，与分区高度无关**。
    ///
    /// ⚠️ 旧口径是 `max(8, (revealHeight - 150) / 2)`，按每个分区自己的 B+C 高度
    /// 把卡片居中 —— 两个高度不同的随手便签，遮挡卡片的顶边就落在不同的位置，
    /// 即用户报的「遮盖内容的顶部对齐不一致」。三段式口径里遮挡层只覆盖 B+C
    /// （从 A 下沿开始），卡片在其内部的位置也必须是所有分区共用的常量，
    /// 才能做到任意两个分区一眼看过去完全对齐。
    static let gateTopInset: CGFloat = 12
}
