import Foundation

/// 常见显示器尺寸的**标准列宽预设表**（黄金值锚点）。
///
/// ## 定位（先读这个，别把它当替代品）
/// 实时计算（`LayoutEngine.autoColumnWidth`）仍是**唯一真值**；本表只是它的
/// 预计算快照，服务两个目的：
/// 1. **新建分区的默认值**：常见分辨率下新建即得正确宽度，不用先点一次「自适应」；
/// 2. **三端对拍锚点**：mac / Windows / Python 持有同一份字面量，任何一端公式
///    实现漂移（舍入、间距数、列数语义变了），对拍与单测会立刻报警。
///
/// ## 表的口径（三端必须逐字一致）
/// - 模式 = 自适应均分（auto）；自定义宽度模式**不走表**；
/// - 列数 = 默认 **5**（`maxColumns` 缺省值）；列数被用户改过 → 直接 miss 回退计算；
/// - 公式 = `floor((屏宽 − (列数+1)×gap) / 列数)`，gap = 16，下限 200；
/// - 键 = **设计逻辑屏宽**（黄金值锚点）。mac 的自适应入口
///   `PhysicalColumnWidth` 先把物理毫米宽映射到这份设计宽，再查本表；
///   不要再用当前缩放档位的 `NSScreen.frame.width` 当键（1680 与 1920
///   可能是同一块物理屏的两个缩放模式）。Windows 端仍按逻辑屏宽查表，
///   待另行同步为物理尺寸。
///
/// 未命中 / 条件不满足 → 返回 nil，调用方回退实时计算。
public enum ScreenSizePresets {

    /// 常见逻辑屏宽 → 标准列宽（5 列、gap 16 预计算）。
    ///
    /// 覆盖：1280/1366/1440/1512(MacBook 14)/1600/1680/1920/2048/2560/3440/3840。
    /// 新增档位时用同一公式复算，并同步 Windows `Services/ScreenSizePresets.cs`
    /// 与 `scripts/crosscheck` 的锚点。
    public static let standardWidths: [Double: Double] = [
        1280: 236,
        1366: 254,
        1440: 268,
        1512: 283,
        1600: 300,
        1680: 316,
        1920: 364,
        2048: 390,
        2560: 492,
        3440: 668,
        3840: 748,
    ]

    /// 表适用的列数（`maxColumns` 缺省值）。其他列数下表值不成立，一律 miss。
    public static let presetColumns = 5

    /// 查表。命中返回标准宽；未命中、列数非默认、或屏宽非法时返回 nil（调用方回退实时计算）。
    public static func standardWidth(screenWidth: Double, columns: Int) -> Double? {
        guard columns == presetColumns, screenWidth > 0 else { return nil }
        return standardWidths[screenWidth]
    }
}
