using System;

namespace DeskIsle.Services
{
    /// <summary>
    /// 折叠 / 展开高度动画的「进行中」状态机 —— 纯逻辑，不依赖 WPF，
    /// 可被 net8.0 测试工程链接编译。
    ///
    /// ⚠️ 为什么需要它：WPF 里 <c>BeginAnimation(dp, null)</c> 移除正在跑的动画时
    /// **不会**触发 <c>Timeline.Completed</c>。而折叠动画一旦被悬停预览打断
    /// （<c>BeginHoverPeek</c> 必须先掐掉残留时钟，否则动画每帧把刚撑开的高度拉回 44），
    /// 旧实现里只在 Completed 里复位的 <c>_isCollapseAnimating</c> 会永久卡在 true：
    /// · <c>SizeChanged</c> 不再把用户拖出的尺寸写回配置（重启即丢）
    /// · <c>LocationChanged</c> 的边缘磁吸被永久跳过
    /// · <c>MinHeight</c> 停在标题栏高度 44
    ///
    /// 所以凡是要移除 Height 动画的入口都必须走 <see cref="Cancel"/>，
    /// 它返回「是否确实掐断了一段进行中的动画、其 Completed 不会再来」，
    /// 调用方据此补做 Completed 里本该做的收尾（恢复下限）。
    /// 与 <see cref="FadeState"/> 同一模式：把「正常结束 / 中途掐断 / 已复位」
    /// 三分支收敛成可断言的纯逻辑。
    /// </summary>
    public sealed class CollapseAnimationState
    {
        private bool _animating;

        public bool IsAnimating => _animating;

        /// <summary>开始一段折叠 / 展开动画。</summary>
        public void Begin() => _animating = true;

        /// <summary>动画自然跑完（Completed 回调）。返回 true 表示确实结束了本段动画。</summary>
        public bool Complete()
        {
            if (!_animating) return false;
            _animating = false;
            return true;
        }

        /// <summary>
        /// 动画被外部掐断（BeginAnimation(dp, null) / 悬停预览 / 连点重开 / 窗口重建）。
        /// 返回 true 表示此前确有一段进行中的动画、且它的 Completed 不会再来 ——
        /// 调用方必须补做收尾，否则状态永久卡住。
        /// </summary>
        public bool Cancel()
        {
            if (!_animating) return false;
            _animating = false;
            return true;
        }
    }
}
