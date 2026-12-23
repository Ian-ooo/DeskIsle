using System;

namespace DeskIsle.Services
{
    /// <summary>
    /// 分区展示模块的三段式口径：A 顶部工具栏 / B 快捷操作栏 / C 内容展示。
    ///
    /// 与 mac <c>Sources/DeskIsle/PartitionSections.swift</c> 同源。把每个分区窗口看成
    /// 自上而下固定的三段，而不是「一个随窗口高度伸缩的 Grid」：
    ///
    /// <code>
    ///   ┌───────────────────────────┐  ← 顶部圆角（恒定，A 的顶边永远在这里）
    ///   │ A  顶部工具栏               │  HeaderRowHeight，所有分区都有，展开/收缩**始终不动**
    ///   ├───────────────────────────┤  1px 分隔线（叠在 B+C 顶部，不占独立行）
    ///   │ B  快捷操作栏               │  仅「映射文件夹 / 代办清单」有
    ///   │ C  分区内容展示             │  随手便签没有 B，直接是 C
    ///   └───────────────────────────┘  ← 底部圆角（跟着当前可见底边走）
    /// </code>
    ///
    /// 组合规则：
    /// · 映射文件夹 (portal) = A + B + C
    /// · 代办清单   (todo)   = A + B + C
    /// · 随手便签   (notes)  = A + C
    ///
    /// 关键结构性约束（mac 端反复出问题的根源都在这里，Windows 端同样适用）：
    /// 1. **A 的几何绝对固定**：不参与动画、不读窗口可用高度、不改 Padding、不随内容插拔重排。
    ///    顶部圆角由卡片形状的**固定顶边**保证，因此永远不会跳变。
    /// 2. **B+C 的几何也固定**：按「展开态的确定高度」一次性布局、常驻挂载，
    ///    既不卸载也不随窗口高度逐帧重算。窗口变高只是把已经画好的 B+C
    ///    逐渐**揭示**出来（裁切底边下移），窗口变矮只是把下半段裁掉。
    ///    这一条同时消灭三类旧问题：内容重排/滑移、卸载重装闪白、
    ///    两条动画曲线错拍导致的「抖一下再还原」。
    /// 3. **圆角形状的高度 = 当前窗口可见高度**，且顶部对齐：顶边固定 → 顶部圆角恒定；
    ///    底边随揭示移动 → 底部圆角始终落在当前最底部可见块上。
    ///      收缩态（可见高度 ≈ A）：底边在 A 底部 → A 底部呈圆角；
    ///      展开态（可见高度 = A + B + C）：底边在 C 底部 → C 底部呈圆角；
    ///      中间态：底边跟着裁切位置平滑下移，圆角一路跟随，不会先方后圆。
    ///
    /// 展开/收缩动效因此只有一条：窗口 Height 按 <see cref="PeekProgress"/> 曲线在
    /// <see cref="HeaderHeight"/>（40）↔ 展开态总高度之间变化。WPF 侧内容零布局动画，
    /// B+C 只被 <c>RevealWindow</c> 的圆角 Clip 逐帧揭示。
    ///
    /// ⚠️ Windows 特有的几何内缩：根 Grid 有 Margin=5、CardBorder 有 BorderThickness=1，
    /// 所以「窗口高度」与「卡片内部高度」差 <see cref="CardInset"/> = 12。
    /// 所有布局计算都要先扣掉它，否则 A 会被撑出可见区、圆角落点差 6px。
    /// </summary>
    public static class PartitionSections
    {
        /// <summary>A：顶部工具栏对应的折叠窗口高度（与 mac PartitionMetrics.headerHeight 同源）。</summary>
        public const double HeaderHeight = PartitionMetrics.HeaderHeight;

        /// <summary>窗口高度 → 卡片内部高度的内缩：根 Grid.Margin 5×2 + CardBorder.BorderThickness 1×2。</summary>
        public const double CardInset = 12;

        /// <summary>A 行在 SectionsRoot 内的固定高度（XAML RowDefinition Height="34"）。</summary>
        public const double HeaderRowHeight = 34;

        /// <summary>A 与 B/C 之间的分隔线厚度（叠在 B+C 顶部，不占独立行）。</summary>
        public const double DividerHeight = 1;

        /// <summary>卡片圆角（与 <see cref="PartitionLook"/> 的全局默认同源）。</summary>
        public static double CornerRadius => PartitionLook.DefaultCornerRadius;

        /// <summary>
        /// 遮挡卡片顶部留白：**固定常量，与分区高度无关**（与 mac <c>PartitionSections.gateTopInset</c> 同源）。
        ///
        /// ⚠️ 旧口径是 <c>max(8, (revealHeight - 150) / 2)</c>，按每个分区自己的 B+C 高度
        /// 把卡片居中 —— 两个高度不同的随手便签，遮挡卡片顶边就落在不同位置，
        /// 即「遮盖内容的顶部对齐不一致」。三段式口径里遮挡层只覆盖 B+C（从 A 下沿开始），
        /// 卡片在其内部的位置也必须是所有分区共用的常量。
        /// </summary>
        public const double GateTopInset = 12;

        /// <summary>是否存在 B 快捷操作栏。
        /// portal：面包屑/排序/搜索/新建/刷新；todo：添加输入框 + 筛选栏；notes：字数统计与导出。</summary>
        public static bool HasQuickBar(string? type)
            => type == "portal" || type == "todo" || type == "invoice" || type == "notes";

        /// <summary>该分区由哪几段组成（用于文档/口径核对，渲染由 PartitionWindow.xaml 分派）。</summary>
        public static string[] Composition(string? type)
            => HasQuickBar(type) ? new[] { "A", "B", "C" } : new[] { "A", "C" };

        /// <summary>B 快捷操作栏在内容视图内的固定高度。
        /// 与 <see cref="PartitionMetrics"/> 的 Chrome 常量同源，仅用于口径核对/度量。</summary>
        public static double QuickBarHeight(string? type)
        {
            if (type == "portal") return PartitionMetrics.ListChromeHeight;
            if (type == "todo") return PartitionMetrics.TodoChromeHeight;
            if (type == "invoice") return PartitionMetrics.InvoiceChromeHeight;
            if (type == "notes") return 20;
            return 0;
        }

        /// <summary>当前窗口高度下，卡片内部的可见高度 = 圆角 Clip 的高度。</summary>
        public static double CardContentHeight(double windowHeight)
            => Math.Max(0, windowHeight - CardInset);

        /// <summary>SectionsRoot 的固定高度：按**展开态**窗口高度一次算出，动画期间不变。</summary>
        public static double SectionsHeight(double expandedWindowHeight)
            => Math.Max(HeaderRowHeight, CardContentHeight(expandedWindowHeight));

        /// <summary>B+C 在**展开态**应有的确定高度（SectionsRoot 减去 A 行）。
        /// 这是内容布局唯一的高度输入，恒定、不随动画变化；分隔线只是叠在它顶部的 1px 描边。</summary>
        public static double RevealHeight(double expandedWindowHeight)
            => Math.Max(0, SectionsHeight(expandedWindowHeight) - HeaderRowHeight);

        /// <summary>当前窗口高度下 B+C 被揭示出来的高度（仅用于说明/度量，不参与布局）。</summary>
        public static double RevealedHeight(double windowHeight)
            => Math.Max(0, CardContentHeight(windowHeight) - HeaderRowHeight);

        // ── 折叠 / 展开 / hover peek 共用的动画曲线 ─────────────────────────
        // 与 mac PartitionPanel.PeekMotion 同源：(0.25, 0.05 / 0.50, 1)，时长 280ms。
        // 旧的 CubicEase(EaseInOut) 是极陡曲线，前 30% 时间只走 11%、中间 20% 走 50%，
        // 观感是「先憋住、突然向下坠一下、再急停」的向下弹跳。
        private const double C1X = 0.25, C1Y = 0.05, C2X = 0.50, C2Y = 1.0;

        /// <summary>曲线「时间比例 → 位移比例」。三次贝塞尔 x(t) 无解析反解，二分求 t 再算 y(t)。</summary>
        public static double PeekProgress(double x)
        {
            x = Math.Min(1, Math.Max(0, x));
            double lo = 0, hi = 1;
            for (int i = 0; i < 24; i++)
            {
                double m = (lo + hi) / 2;
                if (Bez(C1X, C2X, m) < x) lo = m; else hi = m;
            }
            return Bez(C1Y, C2Y, (lo + hi) / 2);
        }

        private static double Bez(double a, double b, double t)
        {
            double u = 1 - t;
            return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t;
        }
    }
}
