using System;
using System.Collections.Generic;

namespace DeskIsle.Services
{
    /// <summary>
    /// 分区显隐「淡入 / 淡出」动画的待隐藏状态机 —— 纯逻辑，不依赖 WPF，
    /// 可被 net8.0 测试工程链接编译。
    ///
    /// ⚠️ 为什么需要它：FadeOut 的 120ms 动画期间窗口 <c>Visibility</c> 仍是 Visible，
    /// 只靠 <c>IsVisible</c> 判断的恢复入口（搜索定位 / 托盘「显示所有分区」）会误判为
    /// 「没被隐藏」而不调 FadeIn，等动画 Completed 又把 Visibility 设回 Hidden
    /// —— 表现为「关闭此分区后立刻恢复无效」。
    ///
    /// 反过来的坑：若只是取消隐藏标记、却没有移除仍在跑的淡出动画时钟，
    /// 动画会继续把 Opacity 拉到 0，而 Completed 又不再隐藏窗口
    /// —— 窗口变成「可见但全透明」。所以 <see cref="CancelPendingHide"/> 必须返回
    /// 「是否需要清理时钟」给调用方，不能只是翻个布尔。
    /// </summary>
    public sealed class FadeState
    {
        private bool _hidePending;

        /// <summary>是否有一次淡出已排期隐藏、但还没落到 Visibility 上。</summary>
        public bool HidePending => _hidePending;

        /// <summary>开始淡出：标记「已排期隐藏」。</summary>
        public void BeginHide() => _hidePending = true;

        /// <summary>
        /// 淡出动画结束回调。返回 true 才应真正把 Visibility 设为 Hidden；
        /// 期间被 Show 取消过则返回 false，避免把刚恢复的窗口又藏起来。
        /// </summary>
        public bool CompleteHide()
        {
            if (!_hidePending) return false;
            _hidePending = false;
            return true;
        }

        /// <summary>
        /// 请求显示。返回 true 表示「此前有未落地的淡出」—— 调用方必须移除仍在跑的
        /// 淡出动画时钟并把 Opacity 拉回 1，否则窗口会停在「可见但全透明」。
        /// </summary>
        public bool CancelPendingHide()
        {
            bool was = _hidePending;
            _hidePending = false;
            return was;
        }
    }
}
