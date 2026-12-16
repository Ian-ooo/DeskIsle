import SwiftUI
import AppKit
import DeskIsleCore
import DeskIsleLayout   // Look / DeskFont / PartitionLook：字号与外观三端同源常量

// MARK: - 顶栏

/// 顶栏内容：新建 / 搜索 / 显隐 ｜ 顶部 / 左侧 / 右侧 ｜ 隐藏导航栏 / 设置 / 退出。
///
/// ⚠️ 「锁定」按钮已**刻意从顶栏移除**（2026-09-30）：它是个**状态型开关**（点了就长期生效，
/// 且按屏独立），却混在一排**动作型按钮**（新建 / 搜索 / 对齐）里 —— 用户不小心点到会以为
/// 「分区怎么突然拖不动了」，而且顶栏没有空间显示「本屏已锁定」这种持续状态。
/// 锁定功能本身**保留**，入口收敛到托盘菜单「锁定分区位置」（同样按屏、且菜单里能看到勾选态），
/// 分区标题栏也仍有一枚分区级锁定按钮。
struct TopBarView: View {
    @ObservedObject var config: Config
    /// 本顶栏所属显示器：显隐按钮与对齐高亮只反映**本屏**状态（多屏分别控制）。
    let screenID: CGDirectDisplayID
    let onToggleHide: () -> Void
    let onAlign: (String) -> Void
    let onAdd: () -> Void
    let onSettings: () -> Void
    let onHideTopBar: () -> Void
    let onQuit: () -> Void

    /// 本屏的对齐模式 —— 多显示器下每屏独立设置，顶栏高亮只反映本屏。
    private var alignMode: String { config.alignMode(forScreen: screenID) }
    /// 本屏分区的显隐态（幽灵模式，按屏独立）—— 读 @Published hiddenScreens，
    /// 眼睛按钮高亮随切换刷新；不同显示器的顶栏互不影响。
    private var hidden: Bool { config.isScreenHidden(screenID) }

    var body: some View {
        // spacing 12 → 10、左右各 16 → 14：顶栏按钮从 11 个增至 13 个后再按 12pt 排布，
        // 理想宽度会超过窗口固定宽度，SwiftUI 便去压缩品牌名 → "DeskIsle" 被拆成两行。
        // 这里先把内容收紧，窗口宽度另由 TopBarPanel 按内容自适应（见 refreshFit）。
        HStack(spacing: 10) {
            Image(systemName: "square.grid.2x2")
                .font(DeskFont.glyph)
                .foregroundStyle(Color.primary)
            Text("DeskIsle")
                .font(DeskFont.header)
                .monospacedDigit()
                // fixedSize(horizontal:) 是关键：不允许横向压缩，文本要么完整显示、
                // 要么由外层撑宽窗口 —— 但绝不会退化成换行/省略号。
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Spacer()

            // 组 1：搜索 / 新建 / 显示隐藏
            // ⚠️ 搜索在新建**之前**（2026-09-30 用户要求）：这两个都是高频入口，
            // 但「先找到已有内容」的频次高于「新建一个」，把搜索放在最外侧更顺手。
            // （「锁定」已移除，理由见本类型文档注释：状态型开关不该混在动作型按钮里）
            topButton("magnifyingglass", "全局搜索（\(AppDelegate.shared?.searchShortcut.display ?? "⌘⌥F")）",
                      active: false) {
                AppDelegate.shared?.openGlobalSearch()
            }
            topButton("plus", "新建分区", active: false) { onAdd() }
            topButton(hidden ? "eye.slash" : "eye",
                      hidden ? "显示分区" : "隐藏分区（仅隐藏，不退出）",
                      active: !hidden) { onToggleHide() }

            divider

            // 组 2：分区排版对齐（顶部 / 左侧 / 右侧）
            topButton("arrow.up.to.line", "顶部横向排序", active: alignMode == "top") { setAlign("top") }
            topButton("arrow.left.to.line", "左侧纵向对齐", active: alignMode == "left") { setAlign("left") }
            topButton("arrow.right.to.line", "右侧纵向对齐", active: alignMode == "right") { setAlign("right") }

            divider

            // 组 3：显示导航栏 / 设置 / 退出
            topButton("chevron.up", "隐藏顶部导航栏", active: false) { onHideTopBar() }
            topButton("gearshape", "全局设置", active: false) { onSettings() }
            topButton("power", "退出 DeskIsle", active: false) { onQuit() }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.white.opacity(0.35), lineWidth: 1)
        )
    }

    private func setAlign(_ mode: String) {
        // align(mode:) 会持久化 alignMode 到 config，@ObservedObject 自动刷新高亮态
        onAlign(mode)
    }

    /// 组间分割竖线。
    ///
    /// ⚠️ 必须用**语义色 `Color.primary`**，不能写 `Color.white.opacity(...)`：
    /// 胶囊背景是 `.ultraThinMaterial`（跟随系统外观），浅色外观下「白线叠浅底」等于隐形 ——
    /// 实测浅色下白 20% 只把底色从 237 抬到 240.5（+3/255 ≈ 1.2% 对比度），肉眼看不见，
    /// 于是四组按钮糊成一片。改用 primary 后：深色外观 = 白线（观感与原来完全一致），
    /// 浅色外观 = 一道深灰细线（237 → 190），两种外观下都真的「分开了」。
    private var divider: some View {
        Rectangle().fill(Color.primary.opacity(0.2))
            .frame(width: 1, height: 16)
            .fixedSize()   // 竖线被压缩会消失，导致两组按钮糊在一起
    }

    /// 顶栏图标按钮。
    ///
    /// `active`：高亮态（当前生效的对齐模式 / 分区是否可见 / 是否锁定）。
    private func topButton(_ icon: String, _ help: String, active: Bool,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(DeskFont.topIcon)
                .foregroundStyle(active ? Color.accentColor : Color.primary)
                .fixedSize()   // 图标不允许被压缩：宁可顶栏变宽，也不要图标叠在一起误点
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
