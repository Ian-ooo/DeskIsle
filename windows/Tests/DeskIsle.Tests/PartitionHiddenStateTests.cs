using DeskIsle.Services;
using Xunit;

namespace DeskIsle.Tests
{
    /// <summary>单分区「关闭（仅隐藏）」的内存态集合断言。</summary>
    public class PartitionHiddenStateTests
    {
        [Fact]
        public void 默认全部可见()
        {
            var s = new PartitionHiddenState();
            Assert.Equal(0, s.Count);
            Assert.False(s.IsHidden("p1"));
        }

        [Fact]
        public void 关闭后再显示可恢复()
        {
            var s = new PartitionHiddenState();
            s.SetHidden("p1", true);
            Assert.True(s.IsHidden("p1"));
            Assert.Equal(1, s.Count);

            s.SetHidden("p1", false);
            Assert.False(s.IsHidden("p1"));
            Assert.Equal(0, s.Count);
        }

        [Fact]
        public void 重复关闭同一分区不重复计数()
        {
            var s = new PartitionHiddenState();
            s.SetHidden("p1", true);
            s.SetHidden("p1", true);
            Assert.Equal(1, s.Count);
        }

        [Fact]
        public void 空id与null一律忽略()
        {
            var s = new PartitionHiddenState();
            s.SetHidden(null, true);
            s.SetHidden("", true);
            Assert.Equal(0, s.Count);
            Assert.False(s.IsHidden(null));
            Assert.False(s.IsHidden(""));
        }

        [Fact]
        public void 显示所有分区清空全部隐藏态()
        {
            var s = new PartitionHiddenState();
            s.SetHidden("p1", true);
            s.SetHidden("p2", true);
            s.SetHidden("p3", true);
            Assert.Equal(3, s.Count);

            s.Clear();
            Assert.Equal(0, s.Count);
            Assert.False(s.IsHidden("p2"));
        }

        [Fact]
        public void 删除分区后Prune清掉残留id()
        {
            var s = new PartitionHiddenState();
            s.SetHidden("p1", true);
            s.SetHidden("gone", true);

            s.Prune(new[] { "p1", "p2" });
            Assert.Equal(1, s.Count);
            Assert.True(s.IsHidden("p1"));
            Assert.False(s.IsHidden("gone"));
        }
    }
}
