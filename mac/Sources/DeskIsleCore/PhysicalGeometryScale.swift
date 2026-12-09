import Foundation

/// **同屏换缩放档位时，按物理毫米尽量不变换算点尺寸**。
///
/// 物理毫米 ≈ points × (物理毫米跨度 / 逻辑点跨度)。
/// 同一块物理屏（同一 `screenKey`）上逻辑分辨率变化、物理毫米不变时：
/// `newPoints = oldPoints × (newLogical / oldLogical)`。
///
/// 若新旧物理毫米都能拿到且有效，则再乘 `oldMM / newMM`
///（同屏一般 ≈ 1；虚拟屏等拿不到毫米时退回「仅用逻辑比」）。
///
/// 只做纯换算；是否写配置、是否只处理同 `screenKey`，由调用方决定。
///
/// ⚠️ **与 `isCustomWidth` 的关系（别搞混两套机制）**：
/// `isCustomWidth` 只挡旧的离散「档位重映射」—— 那套规则把命中黄金值的宽度
/// 当成标准列宽、换档时改成新标准值，用户手动拖出的宽度不该被它改写。
/// 本类型是**连续等比换算**（物理毫米不变），用户拖出的宽度在玻璃上占的物理尺寸同样
/// 要保住：1680 档拖出的 400pt（占屏宽 23.8%）切到 1920 档必须变成 ≈457pt 才是同一块玻璃。
/// 因此调用方（`renormalizeSizesAfterResize`）对 `isCustomWidth` 的分区**照样缩放**，
/// 跳过反而是 bug —— 会让用户拖好的分区在换分辨率后物理尺寸缩水。
public enum PhysicalGeometryScale {

    /// 比例与 1 的差小于此值视为无变化。
    public static let factorEpsilon: Double = 0.001

    public struct Frame: Equatable {
        public var x: Double
        public var y: Double
        public var width: Double
        public var height: Double

        public init(x: Double, y: Double, width: Double, height: Double) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }

    /// 单轴缩放因子。无效输入或无明显变化时返回 `nil`。
    ///
    /// - 有有效新旧物理毫米：`newLogical/oldLogical * oldMM/newMM`
    /// - 否则（虚拟屏等）：仅用 `newLogical/oldLogical`
    public static func axisFactor(oldLogical: Double,
                                  newLogical: Double,
                                  oldPhysicalMM: Double? = nil,
                                  newPhysicalMM: Double? = nil) -> Double? {
        guard oldLogical > 0.5, newLogical > 0.5 else { return nil }
        var factor = newLogical / oldLogical
        if let oldMM = oldPhysicalMM, let newMM = newPhysicalMM,
           oldMM > 1, newMM > 1 {
            factor *= oldMM / newMM
        }
        if abs(factor - 1) < factorEpsilon { return nil }
        return factor
    }

    /// 把一点尺寸按因子换算并四舍五入到整点（落盘用）。
    public static func scaledPoints(_ value: Double, factor: Double) -> Double {
        (value * factor).rounded()
    }

    /// 按宽/高轴分别换算 frame。两轴都无明显变化时返回 `nil`。
    public static func scaleFrame(_ frame: Frame,
                                  oldLogicalWidth: Double,
                                  oldLogicalHeight: Double,
                                  newLogicalWidth: Double,
                                  newLogicalHeight: Double,
                                  oldPhysicalWidthMM: Double? = nil,
                                  oldPhysicalHeightMM: Double? = nil,
                                  newPhysicalWidthMM: Double? = nil,
                                  newPhysicalHeightMM: Double? = nil) -> Frame? {
        let fx = axisFactor(oldLogical: oldLogicalWidth,
                            newLogical: newLogicalWidth,
                            oldPhysicalMM: oldPhysicalWidthMM,
                            newPhysicalMM: newPhysicalWidthMM)
        let fy = axisFactor(oldLogical: oldLogicalHeight,
                            newLogical: newLogicalHeight,
                            oldPhysicalMM: oldPhysicalHeightMM,
                            newPhysicalMM: newPhysicalHeightMM)
        guard fx != nil || fy != nil else { return nil }
        let sx = fx ?? 1
        let sy = fy ?? 1
        return Frame(
            x: scaledPoints(frame.x, factor: sx),
            y: scaledPoints(frame.y, factor: sy),
            width: max(1, scaledPoints(frame.width, factor: sx)),
            height: max(1, scaledPoints(frame.height, factor: sy))
        )
    }

    /// 逻辑尺寸基线的落盘决策（不改分区几何）。
    ///
    /// - 没有旧基线：记录当前逻辑尺寸，**不**换算分区。
    /// - 旧基线与当前一致：不重复写基线，**不**换算分区。
    /// - 旧基线与当前不同：更新基线，并允许调用方按物理比例换算分区。
    public struct BaselineDecision: Equatable {
        /// 应把当前逻辑宽高写入 `logicalSizeByScreen` 并持久化。
        public var recordBaseline: Bool
        /// 应换算已保存分区的 x/y/width/height。
        public var scalePartitions: Bool

        public init(recordBaseline: Bool, scalePartitions: Bool) {
            self.recordBaseline = recordBaseline
            self.scalePartitions = scalePartitions
        }
    }

    public static func baselineDecision(storedWidth: Double?,
                                        storedHeight: Double?,
                                        currentWidth: Double,
                                        currentHeight: Double) -> BaselineDecision {
        guard currentWidth > 0.5, currentHeight > 0.5 else {
            return BaselineDecision(recordBaseline: false, scalePartitions: false)
        }
        guard let sw = storedWidth, let sh = storedHeight, sw > 0.5, sh > 0.5 else {
            return BaselineDecision(recordBaseline: true, scalePartitions: false)
        }
        let same = abs(sw - currentWidth) <= 0.5 && abs(sh - currentHeight) <= 0.5
        if same {
            return BaselineDecision(recordBaseline: false, scalePartitions: false)
        }
        return BaselineDecision(recordBaseline: true, scalePartitions: true)
    }

}
