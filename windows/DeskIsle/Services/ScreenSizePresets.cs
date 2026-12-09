using System;
using System.Collections.Generic;

namespace DeskIsle.Services
{
    /// <summary>
    /// 常见显示器尺寸的**标准列宽预设表**（黄金值锚点）。
    ///
    /// ## 定位（先读这个，别把它当替代品）
    /// 实时计算（<see cref="Config.CalculateStandardWidth"/>）仍是**唯一真值**；本表只是它的
    /// 预计算快照，服务两个目的：
    /// 1. **新建分区的默认值**：常见分辨率下新建即得正确宽度，不用先点一次「自适应高度」；
    /// 2. **三端对拍锚点**：mac（DeskIsleCore/ScreenSizePresets.swift）/ 本端 / 对拍脚本
    ///    持有同一份字面量，任何一端公式实现漂移，对拍与单测会立刻报警。
    ///
    /// ## 表的口径（三端必须逐字一致）
    /// - 模式 = 自适应均分（auto）；自定义宽度模式**不走表**；
    /// - 列数 = 默认 **5**（<see cref="Config.MaxColumns"/> 缺省值）；列数被用户改过 → 直接 miss；
    /// - 公式 = <c>floor((屏宽 − (列数+1)×Gap) / 列数)</c>，Gap = 16，下限 200；
    /// - 键 = 屏幕逻辑宽度（**精确匹配**，不做档位就近——宁可 miss 也不给错值）。
    ///
    /// 纯字符串/数值运算、不碰任何 Windows API —— 为了能进 <c>DeskIsle.Tests</c>。
    /// </summary>
    public static class ScreenSizePresets
    {
        /// <summary>常见逻辑屏宽 → 标准列宽（5 列、gap 16 预计算）。</summary>
        public static readonly IReadOnlyDictionary<double, double> StandardWidths =
            new Dictionary<double, double>
            {
                [1280] = 236,
                [1366] = 254,
                [1440] = 268,
                [1512] = 283,
                [1600] = 300,
                [1680] = 316,
                [1920] = 364,
                [2048] = 390,
                [2560] = 492,
                [3440] = 668,
                [3840] = 748,
            };

        /// <summary>表适用的列数（<see cref="Config.MaxColumns"/> 缺省值）。其他列数下一律 miss。</summary>
        public const int PresetColumns = 5;

        /// <summary>查表。命中返回标准宽；未命中、列数非默认、或屏宽非法时返回 null。</summary>
        public static double? StandardWidth(double screenWidth, int columns)
        {
            if (columns != PresetColumns || screenWidth <= 0) return null;
            return StandardWidths.TryGetValue(screenWidth, out var hit) ? hit : (double?)null;
        }
    }
}
