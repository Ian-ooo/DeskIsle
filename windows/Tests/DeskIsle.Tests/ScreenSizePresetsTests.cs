using System;
using DeskIsle.Services;
using Xunit;

namespace DeskIsle.Tests
{
    /// <summary>
    /// 常见显示器尺寸预设表（<see cref="ScreenSizePresets"/>）。
    ///
    /// 表的定位是「实时计算的预计算快照 + 三端对拍锚点」，两条约定各有一组用例：
    /// 1. **表值必须等于公式复算** —— 公式在测试里独立手写（不引用 Config/LayoutEngine），
    ///    哪天哪端的实现漂了，这组用例会先红；
    /// 2. **命中边界** —— 列数非默认、屏宽非法、未收录的分辨率一律 miss（回退计算）。
    ///
    /// ⚠️ 表值与 mac `DeskIsleCore/ScreenSizePresets.swift` 是同一份字面量：
    /// 改任何一档都要三端同步，跑两端的这组测试确认。
    /// </summary>
    public class ScreenSizePresetsTests
    {
        /// <summary>三端共享公式：floor((w − (cols+1)×gap) / cols)，下限 200。故意不引用被测实现。</summary>
        private static double Formula(double screenWidth, int columns = 5, double gap = 16.0)
        {
            double calculated = Math.Floor((screenWidth - (columns + 1) * gap) / columns);
            return Math.Max(200.0, calculated);
        }

        [Fact]
        public void EveryPresetMatchesFormula()
        {
            foreach (var kv in ScreenSizePresets.StandardWidths)
            {
                double expected = Formula(kv.Key);
                Assert.True(Math.Abs(expected - kv.Value) < 0.5,
                    $"{(int)kv.Key} 档的表值漂了：表 {kv.Value} ≠ 公式 {expected}");
            }
        }

        [Fact]
        public void KnownAnchorValues()
        {
            // 三端对拍黄金值：1920→364（外接屏档）、1680→316（漂移事故里的内置屏档）。
            Assert.Equal(364, ScreenSizePresets.StandardWidths[1920]);
            Assert.Equal(316, ScreenSizePresets.StandardWidths[1680]);
            Assert.Equal(283, ScreenSizePresets.StandardWidths[1512]);
        }

        [Fact]
        public void HitRequiresDefaultColumns()
        {
            Assert.Equal(364, ScreenSizePresets.StandardWidth(1920, 5));
            // 列数被用户改过（4/6 都在 clamp 范围内）→ miss，回退实时计算
            Assert.Null(ScreenSizePresets.StandardWidth(1920, 4));
            Assert.Null(ScreenSizePresets.StandardWidth(1920, 6));
        }

        [Fact]
        public void MissOnUncollectedOrInvalidWidth()
        {
            // 未收录的分辨率 → miss，**不做就近档位**
            Assert.Null(ScreenSizePresets.StandardWidth(1921, 5));
            Assert.Null(ScreenSizePresets.StandardWidth(2160, 5));
            // 非法屏宽
            Assert.Null(ScreenSizePresets.StandardWidth(0, 5));
            Assert.Null(ScreenSizePresets.StandardWidth(-1920, 5));
        }
    }
}
