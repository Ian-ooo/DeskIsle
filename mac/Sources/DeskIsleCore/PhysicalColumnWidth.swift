import Foundation

/// 按**物理显示器尺寸**决定自适应标准列宽，并换算到**当前逻辑分辨率**下的点。
///
/// 用户口径（更新后）：玻璃上的物理毫米尽量不变。同一块物理屏在
/// 1680×1050 ↔ 1920×1200 之间切换时，标准列宽的**点数**应随逻辑分辨率换算
/// （316 → ≈361），而不是钉死在设计档的 316。
///
/// 做法：
/// 1. `CGDisplayScreenSize` 毫米宽按就近锚点 → **设计逻辑屏宽**（如内置 → 1680）；
/// 2. 在设计宽上算标准列宽（命中 `ScreenSizePresets` 黄金值，如 316）；
/// 3. 若调用方传入**当前逻辑宽**，再按 `PhysicalGeometryScale` 换到当前档：
///    `points × (currentLogical / designLogical)`。
///
/// 拿不到毫米时返回 nil，调用方回退逻辑 `frame.width` 查表。
/// Windows 端仍可能按逻辑屏宽查表；mac 这条物理路径需另行同步。
public enum PhysicalColumnWidth {

    /// 物理屏宽（毫米）→ 设计逻辑屏宽（点）。就近匹配，不插值。
    public static let designWidthAnchorsMM: [(physicalWidthMM: Double, designWidth: Double)] = [
        (250, 1280),   // 小屏
        (286, 1440),   // ~13″
        (302, 1512),   // ~14″
        (331, 1680),   // ~15–16″（本机内置实测 330.8）
        (400, 1680),   // ~17″ 仍落在 1680 档，避免过早跳到 1920
        (480, 1920),   // ~21–22″
        (527, 1920),   // ~24″（本机外接实测 524.4）
        (598, 2560),   // ~27″ 16:9
        (800, 3440),   // ~34″ 带鱼
        (900, 3840),   // 更大 4K
    ]

    /// 毫米无效时返回 nil，调用方回退逻辑 `frame.width`（仅虚拟屏等拿不到 EDID 尺寸时）。
    public static func designScreenWidth(physicalWidthMM: Double,
                                         physicalHeightMM: Double) -> Double? {
        guard physicalWidthMM > 1, physicalHeightMM > 1 else { return nil }
        return nearestDesignWidth(physicalWidthMM: physicalWidthMM,
                                  anchors: designWidthAnchorsMM)
    }

    /// 物理尺寸 → 设计档标准列宽（点，尚未换算到当前逻辑分辨率）。
    public static func designStandardWidth(physicalWidthMM: Double,
                                           physicalHeightMM: Double,
                                           columns: Int,
                                           gap: Double = 16,
                                           minimum: Double = 200) -> (designWidth: Double, columnWidth: Double)? {
        guard let design = designScreenWidth(physicalWidthMM: physicalWidthMM,
                                             physicalHeightMM: physicalHeightMM) else {
            return nil
        }
        let column: Double
        if columns == ScreenSizePresets.presetColumns,
           let preset = ScreenSizePresets.standardWidth(screenWidth: design, columns: columns) {
            column = preset
        } else {
            let cols = max(1, columns)
            column = max(minimum, floor((design - Double(cols + 1) * gap) / Double(cols)))
        }
        return (design, column)
    }

    /// 物理尺寸 → 当前逻辑分辨率下的标准列宽（点）。
    ///
    /// - Parameter currentLogicalWidth: 当前 `NSScreen.frame.width`。
    ///   传入后按设计宽→当前宽换算，使玻璃上物理毫米贴近设计档；
    ///   不传则返回设计档点数（旧行为，仅用于对照）。
    public static func standardWidth(physicalWidthMM: Double,
                                     physicalHeightMM: Double,
                                     columns: Int,
                                     currentLogicalWidth: Double? = nil,
                                     gap: Double = 16,
                                     minimum: Double = 200) -> Double? {
        guard let pair = designStandardWidth(physicalWidthMM: physicalWidthMM,
                                             physicalHeightMM: physicalHeightMM,
                                             columns: columns, gap: gap, minimum: minimum) else {
            return nil
        }
        guard let logical = currentLogicalWidth, logical > 0.5 else {
            return pair.columnWidth
        }
        guard let factor = PhysicalGeometryScale.axisFactor(
            oldLogical: pair.designWidth, newLogical: logical) else {
            return pair.columnWidth
        }
        return max(minimum, PhysicalGeometryScale.scaledPoints(pair.columnWidth, factor: factor))
    }

    public static func nearestDesignWidth(
        physicalWidthMM: Double,
        anchors: [(physicalWidthMM: Double, designWidth: Double)]
    ) -> Double {
        precondition(!anchors.isEmpty)
        var best = anchors[0]
        var bestDist = abs(anchors[0].physicalWidthMM - physicalWidthMM)
        for a in anchors.dropFirst() {
            let d = abs(a.physicalWidthMM - physicalWidthMM)
            if d < bestDist {
                best = a
                bestDist = d
            }
        }
        return best.designWidth
    }
}
