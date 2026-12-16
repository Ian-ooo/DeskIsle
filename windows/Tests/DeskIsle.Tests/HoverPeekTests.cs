using DeskIsle.Services;
using Xunit;

namespace DeskIsle.Tests
{
    /// <summary>折叠分区悬停预览的展开高度：至少看得见内容，且不能掉出工作区。</summary>
    public class HoverPeekTests
    {
        private const double Bottom = 1030.0;
        private const double Margin = 16.0;

        [Fact]
        public void 有足够空间时用存储的展开高度()
        {
            Assert.Equal(554.0, PartitionMetrics.HoverPeekHeight(554, 191, Bottom, Margin));
        }

        [Fact]
        public void 存储高度过小也至少展开到200()
        {
            Assert.Equal(200.0, PartitionMetrics.HoverPeekHeight(100, 191, Bottom, Margin));
            Assert.Equal(200.0, PartitionMetrics.HoverPeekHeight(0, 191, Bottom, Margin));
        }

        [Fact]
        public void 靠近底边时夹到工作区内()
        {
            // 1030 - 900 - 16 = 114
            Assert.Equal(114.0, PartitionMetrics.HoverPeekHeight(554, 900, Bottom, Margin));
        }

        [Fact]
        public void 窗口已在可视区外时保持标题栏高度()
        {
            Assert.Equal(PartitionMetrics.HeaderHeight,
                PartitionMetrics.HoverPeekHeight(554, 1020, Bottom, Margin));
        }

        [Fact]
        public void 任意位置都不会越过工作区底边()
        {
            for (double top = -200; top <= 1200; top += 25)
            {
                double h = PartitionMetrics.HoverPeekHeight(554, top, Bottom, Margin);
                Assert.True(h >= PartitionMetrics.HeaderHeight, $"top={top} h={h}");
                Assert.True(top + h + Margin <= Bottom + 0.001 || h <= PartitionMetrics.HeaderHeight,
                    $"top={top} h={h} 越过底边");
            }
        }
    }
}
