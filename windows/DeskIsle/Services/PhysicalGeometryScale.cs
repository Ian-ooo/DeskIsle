using System;

namespace DeskIsle.Services
{
    /// <summary>
    /// **同屏换缩放档位时，按物理毫米尽量不变换算点尺寸**（与 mac
    /// <c>DeskIsleCore/PhysicalGeometryScale.swift</c> 同一份口径，改动必须两端同步）。
    ///
    /// 物理毫米 ≈ 逻辑点 × (物理毫米跨度 / 逻辑点跨度)。同一块物理屏
    /// （同一稳定键）上逻辑分辨率变化、物理毫米不变时：
    /// <c>newPoints = oldPoints × (newLogical / oldLogical)</c>。
    ///
    /// ⚠️ 与 <c>IsCustomWidth</c> 的关系：后者只挡旧的「档位重映射」，
    /// 不挡这里的连续等比换算 —— 用户拖出的宽度在玻璃上的物理尺寸同样要保住。
    /// </summary>
    public static class PhysicalGeometryScale
    {
        /// <summary>比例与 1 的差小于此值视为无变化。</summary>
        public const double FactorEpsilon = 0.001;

        public struct Frame
        {
            public double X;
            public double Y;
            public double Width;
            public double Height;

            public Frame(double x, double y, double width, double height)
            {
                X = x;
                Y = y;
                Width = width;
                Height = height;
            }
        }

        /// <summary>
        /// 单轴缩放因子。无效输入或无明显变化时返回 <see langword="null"/>。
        /// 有有效新旧物理毫米时再乘 <c>oldMM / newMM</c>（同屏一般 ≈ 1）；
        /// 拿不到毫米就只用逻辑比。
        /// </summary>
        public static double? AxisFactor(double oldLogical, double newLogical,
            double? oldPhysicalMM = null, double? newPhysicalMM = null)
        {
            if (oldLogical <= 0.5 || newLogical <= 0.5) return null;
            double factor = newLogical / oldLogical;
            if (oldPhysicalMM.HasValue && newPhysicalMM.HasValue &&
                oldPhysicalMM.Value > 1 && newPhysicalMM.Value > 1)
            {
                factor *= oldPhysicalMM.Value / newPhysicalMM.Value;
            }
            if (Math.Abs(factor - 1) < FactorEpsilon) return null;
            return factor;
        }

        /// <summary>按因子换算并四舍五入到整点（落盘用）。与 Swift <c>rounded()</c> 同口径。</summary>
        public static double ScaledPoints(double value, double factor)
            => Math.Round(value * factor, MidpointRounding.AwayFromZero);

        /// <summary>按宽/高轴分别换算 frame。两轴都无明显变化时返回 <see langword="null"/>。</summary>
        public static Frame? ScaleFrame(Frame frame,
            double oldLogicalWidth, double oldLogicalHeight,
            double newLogicalWidth, double newLogicalHeight,
            double? oldPhysicalWidthMM = null, double? oldPhysicalHeightMM = null,
            double? newPhysicalWidthMM = null, double? newPhysicalHeightMM = null)
        {
            double? fx = AxisFactor(oldLogicalWidth, newLogicalWidth,
                oldPhysicalWidthMM, newPhysicalWidthMM);
            double? fy = AxisFactor(oldLogicalHeight, newLogicalHeight,
                oldPhysicalHeightMM, newPhysicalHeightMM);
            if (!fx.HasValue && !fy.HasValue) return null;
            double sx = fx ?? 1.0;
            double sy = fy ?? 1.0;
            return new Frame(
                ScaledPoints(frame.X, sx),
                ScaledPoints(frame.Y, sy),
                Math.Max(1, ScaledPoints(frame.Width, sx)),
                Math.Max(1, ScaledPoints(frame.Height, sy)));
        }

        /// <summary>逻辑尺寸基线的落盘决策（不改分区几何）。</summary>
        public struct BaselineDecision
        {
            /// <summary>应把当前逻辑宽高写入 <c>logicalSizeByScreen</c> 并持久化。</summary>
            public bool RecordBaseline;
            /// <summary>应换算已保存分区的 x/y/width/height。</summary>
            public bool ScalePartitions;

            public BaselineDecision(bool recordBaseline, bool scalePartitions)
            {
                RecordBaseline = recordBaseline;
                ScalePartitions = scalePartitions;
            }
        }

        /// <summary>
        /// - 没有旧基线：记录当前逻辑尺寸，不换算分区。
        /// - 旧基线与当前一致：都不做。
        /// - 旧基线与当前不同：更新基线，并允许调用方按物理比例换算分区。
        /// </summary>
        public static BaselineDecision DecideBaseline(double? storedWidth, double? storedHeight,
            double currentWidth, double currentHeight)
        {
            if (currentWidth <= 0.5 || currentHeight <= 0.5)
                return new BaselineDecision(false, false);
            if (!storedWidth.HasValue || !storedHeight.HasValue ||
                storedWidth.Value <= 0.5 || storedHeight.Value <= 0.5)
                return new BaselineDecision(true, false);
            bool same = Math.Abs(storedWidth.Value - currentWidth) <= 0.5 &&
                        Math.Abs(storedHeight.Value - currentHeight) <= 0.5;
            return same
                ? new BaselineDecision(false, false)
                : new BaselineDecision(true, true);
        }
    }
}
