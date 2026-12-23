using DeskIsle.Services;
using Xunit;

namespace DeskIsle.Tests
{
    /// <summary>
    /// 折叠 / 展开动画的状态机：重点覆盖「动画被 BeginAnimation(dp, null) 掐断」这一分支。
    /// WPF 里移除动画不触发 Timeline.Completed，光靠回调复位会永久卡住 —— 见
    /// PartitionWindow.CancelHeightAnimation（尺寸不落盘 / 磁吸失效 / 下限卡 40）。
    /// </summary>
    public class CollapseAnimationStateTests
    {
        [Fact]
        public void 初始不在动画中()
        {
            var s = new CollapseAnimationState();
            Assert.False(s.IsAnimating);
        }

        [Fact]
        public void 开始动画后处于动画中_正常结束才复位()
        {
            var s = new CollapseAnimationState();
            s.Begin();
            Assert.True(s.IsAnimating);
            Assert.True(s.Complete());
            Assert.False(s.IsAnimating);
        }

        [Fact]
        public void 重复结束不误报()
        {
            var s = new CollapseAnimationState();
            s.Begin();
            Assert.True(s.Complete());
            Assert.False(s.Complete());
        }

        [Fact]
        public void 动画被掐断时必须复位且返回需要补收尾()
        {
            var s = new CollapseAnimationState();
            s.Begin();
            // 折叠动画跑到一半，悬停预览掐掉残留时钟：Completed 不会来，
            // 调用方必须靠这个返回值补做 ApplyMinHeight、并让尺寸/磁吸恢复工作。
            Assert.True(s.Cancel());
            Assert.False(s.IsAnimating);
        }

        [Fact]
        public void 掐断后迟到的Completed不会把状态弄乱()
        {
            var s = new CollapseAnimationState();
            s.Begin();
            Assert.True(s.Cancel());
            // 万一 WPF 仍把旧时钟的 Completed 派发过来：不能返回 true，
            // 否则调用方会用旧 target 覆盖掐断后设好的新高度。
            Assert.False(s.Complete());
            Assert.False(s.IsAnimating);
        }

        [Fact]
        public void 没有动画在跑时掐断不误报()
        {
            var s = new CollapseAnimationState();
            Assert.False(s.Cancel());
            Assert.False(s.IsAnimating);
        }

        [Fact]
        public void 掐断后可立即开启新动画_连点折叠场景()
        {
            var s = new CollapseAnimationState();
            s.Begin();
            Assert.True(s.Cancel());
            s.Begin();                       // 连点：掐掉上一段，立刻开新动画
            Assert.True(s.IsAnimating);
            Assert.True(s.Complete());
            Assert.False(s.IsAnimating);
        }

        [Fact]
        public void 掐断后尺寸落盘与磁吸的闸门都打开()
        {
            var s = new CollapseAnimationState();
            s.Begin();
            Assert.True(s.IsAnimating);
            s.Cancel();
            // 这两个判断就是 OnSizeChanged / OnLocationChanged 里的实际条件
            Assert.False(s.IsAnimating);
            Assert.True(!s.IsAnimating);
        }
    }
}
