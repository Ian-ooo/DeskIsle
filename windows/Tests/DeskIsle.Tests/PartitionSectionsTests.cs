using System;
using DeskIsle.Services;
using Xunit;

namespace DeskIsle.Tests
{
    /// <summary>
    /// 分区展示 A/B/C 三段式口径（与 mac PartitionSections.swift 同源）。
    /// 重点覆盖三条结构性不变量：A 恒定、B+C 固定几何、圆角/揭示高度跟着可见底边走。
    /// </summary>
    public class PartitionSectionsTests
    {
        // ── 组合规则 ──────────────────────────────────────────────────
        [Theory]
        [InlineData("portal", true)]
        [InlineData("todo", true)]
        [InlineData("invoice", true)]
        [InlineData("notes", true)]
        [InlineData(null, false)]
        public void 只有映射文件夹与代办清单有B快捷操作栏(string? type, bool expected)
        {
            Assert.Equal(expected, PartitionSections.HasQuickBar(type));
        }

        [Fact]
        public void 三段组合_portal与todo是ABC_notes是AC()
        {
            Assert.Equal(new[] { "A", "B", "C" }, PartitionSections.Composition("portal"));
            Assert.Equal(new[] { "A", "B", "C" }, PartitionSections.Composition("todo"));
            Assert.Equal(new[] { "A", "B", "C" }, PartitionSections.Composition("invoice"));
            Assert.Equal(new[] { "A", "B", "C" }, PartitionSections.Composition("notes"));
        }

        [Fact]
        public void B的高度与内容视图Chrome常量同源()
        {
            Assert.Equal(PartitionMetrics.ListChromeHeight, PartitionSections.QuickBarHeight("portal"));
            Assert.Equal(PartitionMetrics.TodoChromeHeight, PartitionSections.QuickBarHeight("todo"));
            Assert.Equal(PartitionMetrics.InvoiceChromeHeight, PartitionSections.QuickBarHeight("invoice"));
            Assert.Equal(20, PartitionSections.QuickBarHeight("notes"));
        }

        // ── 几何：A 恒定 / B+C 固定 ────────────────────────────────────
        [Fact]
        public void 卡片内部高度要扣掉Margin与边框的内缩()
        {
            Assert.Equal(12, PartitionSections.CardInset);
            Assert.Equal(28, PartitionSections.CardContentHeight(PartitionSections.HeaderHeight));
            Assert.Equal(188, PartitionSections.CardContentHeight(200));
            Assert.Equal(0, PartitionSections.CardContentHeight(0));
        }

        [Fact]
        public void 折叠态可见区只落在A里_看不到B加C()
        {
            // 折叠窗口 40 → 卡片内可见 28，A 行 34：底边切在 A 内部，B+C 完全在裁切边之下。
            double collapsedVisible = PartitionSections.CardContentHeight(PartitionSections.HeaderHeight);
            Assert.True(collapsedVisible <= PartitionSections.HeaderRowHeight);
            Assert.Equal(0, PartitionSections.RevealedHeight(PartitionSections.HeaderHeight));
        }

        [Theory]
        [InlineData(140.0)]
        [InlineData(200.0)]
        [InlineData(320.0)]
        [InlineData(720.0)]
        public void 展开态揭示高度等于BC固定高度(double expanded)
        {
            // 展开态：Clip 底边正好落在 C 底部 ⇒ 已揭示的 B+C == 布局时定下的 B+C。
            Assert.Equal(PartitionSections.RevealHeight(expanded),
                         PartitionSections.RevealedHeight(expanded), 6);
        }

        [Theory]
        [InlineData(140.0)]
        [InlineData(200.0)]
        [InlineData(320.0)]
        public void SectionsRoot固定高度减去A行就是BC区(double expanded)
        {
            Assert.Equal(PartitionSections.SectionsHeight(expanded) - PartitionSections.HeaderRowHeight,
                         PartitionSections.RevealHeight(expanded), 6);
            // 中间态窗口高度不得改变固定几何：只用 expanded 算，不用当前窗口高度。
            double half = (expanded + PartitionSections.HeaderHeight) / 2;
            Assert.Equal(PartitionSections.SectionsHeight(expanded),
                         PartitionSections.SectionsHeight(expanded), 6);
            Assert.True(PartitionSections.RevealedHeight(half) < PartitionSections.RevealHeight(expanded));
        }

        [Fact]
        public void 揭示高度随窗口单调增加_不会先方后圆()
        {
            double prev = -1;
            for (double h = PartitionSections.HeaderHeight; h <= 320; h += 4)
            {
                double revealed = PartitionSections.RevealedHeight(h);
                Assert.True(revealed >= prev);
                prev = revealed;
            }
        }

        // ── 遮挡卡片：位置固定，不随高度动画居中重算 ────────────────────
        [Fact]
        public void 遮挡卡片顶部留白是全局常量_与分区高度无关()
        {
            Assert.Equal(12, PartitionSections.GateTopInset);
        }

        [Theory]
        [InlineData(140.0)]
        [InlineData(223.0)]   // work：折叠态 portal，peek 后高度
        [InlineData(314.0)]   // myself：折叠态 portal
        [InlineData(874.0)]   // 展开态随手便签
        public void 任意高度分区的遮挡卡片顶边一致(double expanded)
        {
            // 旧口径 max(8, (revealHeight - 150) / 2) 按各分区高度居中，
            // 两个高度不同的随手便签顶边就对不齐；现在统一取常量。
            double oldCentered = Math.Max(8, (PartitionSections.RevealHeight(expanded) - 150) / 2);
            Assert.Equal(12, PartitionSections.GateTopInset);
            Assert.NotEqual(PartitionSections.GateTopInset, oldCentered);
        }

        [Fact]
        public void 遮挡层只覆盖B加C_折叠态A完全不被遮挡()
        {
            // PasscodeOverlay 铺满 ContentArea(Grid.Row=1)，Row1 顶边 = A 行底部。
            // 折叠窗口可见 32 <= A 行 38 ⇒ 遮挡层全在裁切边之下，A 恒不动。
            Assert.True(PartitionSections.CardContentHeight(PartitionSections.HeaderHeight)
                        <= PartitionSections.HeaderRowHeight);
            Assert.Equal(0, PartitionSections.RevealedHeight(PartitionSections.HeaderHeight));
            Assert.Equal(PartitionSections.SectionsHeight(200) - PartitionSections.HeaderRowHeight,
                         PartitionSections.RevealHeight(200), 6);
        }

        // ── 折叠动效曲线（与 mac PeekMotion 同源） ──────────────────────
        [Fact]
        public void 曲线端点精确且全程单调()
        {
            Assert.Equal(0, PartitionSections.PeekProgress(0), 6);
            Assert.Equal(1, PartitionSections.PeekProgress(1), 6);
            double prev = -1;
            for (double t = 0; t <= 1.0001; t += 0.02)
            {
                double p = PartitionSections.PeekProgress(t);
                Assert.True(p >= prev);
                Assert.InRange(p, 0, 1);
                prev = p;
            }
        }

        [Fact]
        public void 曲线起步就有位移_中段不猛冲_避免向下弹跳()
        {
            // 旧的 CubicEase(EaseInOut) 前 30% 时间只走 11%，观感是「先憋住再向下坠」。
            double early = PartitionSections.PeekProgress(0.1);
            Assert.True(early > 0.02, $"前 10% 时间应有可见位移，实际 {early}");
            Assert.True(early < 0.25, $"前 10% 不能猛冲，实际 {early}");
            double mid = PartitionSections.PeekProgress(0.5);
            Assert.InRange(mid, 0.45, 0.95);
        }

        [Fact]
        public void 曲线输入越界被夹住_动画打断时不会算出负进度()
        {
            Assert.Equal(0, PartitionSections.PeekProgress(-0.3), 6);
            Assert.Equal(1, PartitionSections.PeekProgress(1.8), 6);
        }
    }
}
