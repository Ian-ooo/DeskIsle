using DeskIsle.Services;
using Xunit;

namespace DeskIsle.Tests
{
    /// <summary>淡出动画「半拍」状态机：关闭后立刻恢复不能被动画回调再藏回去。</summary>
    public class FadeStateTests
    {
        [Fact]
        public void 初始无待隐藏排期()
        {
            var s = new FadeState();
            Assert.False(s.HidePending);
            Assert.False(s.CompleteHide());   // 没有排期就不该隐藏
        }

        [Fact]
        public void 淡出完成后应真正隐藏且只生效一次()
        {
            var s = new FadeState();
            s.BeginHide();
            Assert.True(s.HidePending);
            Assert.True(s.CompleteHide());
            Assert.False(s.HidePending);
            Assert.False(s.CompleteHide());   // 重复回调不得再隐藏
        }

        [Fact]
        public void 动画进行中恢复会取消隐藏排期()
        {
            var s = new FadeState();
            s.BeginHide();
            Assert.True(s.CancelPendingHide());   // 必须清理仍在跑的淡出时钟
            Assert.False(s.HidePending);
            Assert.False(s.CompleteHide());       // 之后到达的旧回调不得把窗口藏回去
        }

        [Fact]
        public void 已可见时恢复不需要清理时钟()
        {
            var s = new FadeState();
            Assert.False(s.CancelPendingHide());
            s.BeginHide();
            Assert.True(s.CompleteHide());       // 正常隐藏
            Assert.False(s.CancelPendingHide()); // 隐藏落地后再显示，走正常淡入
        }

        [Fact]
        public void 连续多次淡出仍只隐藏一次()
        {
            var s = new FadeState();
            s.BeginHide();
            s.BeginHide();
            Assert.True(s.CompleteHide());
            Assert.False(s.CompleteHide());
        }
    }
}
