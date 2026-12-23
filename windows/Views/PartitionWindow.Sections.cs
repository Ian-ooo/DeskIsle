using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using DeskIsle.Controls;
using DeskIsle.Models;
using DeskIsle.Native;
using DeskIsle.Services;

namespace DeskIsle.Views
{
    public partial class PartitionWindow : Window
    {
        // MARK: - 三段式揭示（A 恒定 / B+C 固定几何 / 裁切窗口逐帧揭示）
        /// <summary>
        /// 把 RevealWindow 的 Clip 更新成**当前可见区**的圆角矩形。
        ///
        /// 这是三段式口径第 3 条的落地点：顶边永远在 0（A 的顶边），底边跟着窗口
        /// 可见高度走 ⇒ 收缩态底边落在 A 底部、展开态落在 C 底部、中间态一路跟随，
        /// 圆角不会「先方后圆」。半径由 <see cref="PartitionSections.CornerRadius"/> 统一给出，
        /// 与 CardBorder 自身的 CornerRadius 同源，不再两处各写一个数。
        /// </summary>
        private void ApplyRevealClip()
        {
            double w = Math.Max(0, RevealWindow.ActualWidth);
            double h = Math.Max(0, RevealWindow.ActualHeight);
            double r = PartitionSections.CornerRadius;
            RevealWindow.Clip = new RectangleGeometry(
                new Rect(0, 0, w, h), Math.Min(r, w / 2), Math.Min(r, h / 2));
        }

        /// <summary>
        /// 裁切窗口尺寸变化的唯一入口。高度动画期间每帧触发，只做两件**不碰布局内容**的事：
        /// 更新圆角 Clip、把固定几何的宽度对齐到当前卡片宽度。
        /// ⚠️ 这里刻意不改 <c>SectionsRoot.Height</c> —— B+C 的几何必须恒定，
        /// 否则又回到「内容随窗口高度重排」的老问题。
        /// </summary>
        private void OnRevealWindowSizeChanged(object sender, SizeChangedEventArgs e)
        {
            ApplyRevealClip();
            SectionsRoot.Width = Math.Max(0, RevealWindow.ActualWidth);
        }

        /// <summary>
        /// 按展开态窗口高度一次性定下 A / B+C 的固定几何与遮挡卡片留白。
        /// 只在**稳定态**（构造、设置面板应用、预设、自适应、同步几何、用户拖拽定稿）调用，
        /// 动画期间绝不调用 —— 这正是 mac「B+C 常驻挂载、不读逐帧高度」的等价实现。
        /// </summary>
        private void ApplySectionGeometry()
        {
            double expanded = ExpandedWindowHeight;
            SectionsRoot.Width = Math.Max(0, RevealWindow.ActualWidth > 0
                ? RevealWindow.ActualWidth
                : Width - PartitionSections.CardInset);
            SectionsRoot.Height = PartitionSections.SectionsHeight(expanded);
            // 遮挡卡片顶部留白是全局常量，与分区高度无关：
            // 两个高度不同的随手便签（以及折叠态 peek 的分区）遮挡卡片顶边必须一致。
            // 旧写法按各自 B+C 高度居中，正是「顶部对齐不一致」的根因。
            GateCard.Margin = new Thickness(0, PartitionSections.GateTopInset, 0, 0);
            ApplyRevealClip();
        }

        /// <summary>
        /// 唯一的高度动画入口：折叠、展开、hover peek 三者共用同一条
        /// <see cref="PeekEase"/> 280ms 曲线，避免两条曲线叠加把观感放大。
        /// 内容侧零布局动画 —— B+C 只被 <see cref="ApplyRevealClip"/> 逐帧揭示。
        /// </summary>
        private void AnimateHeightTo(double target)
        {
            CancelHeightAnimation();           // 连点 / hover 打断时从当前中间高度平滑接续
            MinHeight = PartitionSections.HeaderHeight;  // 动画期放开下限，头几帧不被夹到用户最小高度
            if (Math.Abs(Height - target) < 0.5)
            {
                Height = target;
                ApplyMinHeight();
                return;
            }
            _collapseAnim.Begin();
            var anim = new DoubleAnimation
            {
                To = target,
                Duration = PeekDuration,
                EasingFunction = new PeekEase()
            };
            anim.Completed += (_, _) =>
            {
                BeginAnimation(HeightProperty, null);
                // 被 CancelHeightAnimation 掐断的动画不会走到这里；万一走到，
                // Complete() 返回 false，绝不能用旧 target 覆盖掐断后设好的新高度。
                if (!_collapseAnim.Complete()) return;
                Height = target;
                ApplyMinHeight();
            };
            BeginAnimation(HeightProperty, anim);
        }

        /// <summary>
        /// 掐掉 HeightProperty 上正在跑的折叠 / 展开动画，并补做 Completed 里本该做的收尾。
        ///
        /// ⚠️ WPF 的 <c>BeginAnimation(dp, null)</c> 移除动画时<b>不触发</b> Timeline.Completed
        /// （Completed 只在动画自然跑到终点时触发）。而动画把「复位动画期状态、
        /// 恢复 MinHeight」放在 Completed 回调里 —— 于是「折叠动画跑到一半被悬停预览打断」
        /// 会让状态机永久卡在 IsAnimating=true：
        ///   · OnSizeChanged 被压制 ⇒ 用户之后拖出的尺寸再也不写回配置（重启即丢）
        ///   · OnLocationChanged 被压制 ⇒ 边缘磁吸永久失效
        /// 所有掐断点（连点、悬停预览开始 / 结束、几何复原）都必须走这里。
        ///
        /// ⚠️ 下限恢复**刻意不在这里做**：展开态下限 ≥140 会把刚钉住的动画中间高度
        /// 当场撑到 140，等于把收放打断成一次跳变。由各调用方在最终态调 ApplyMinHeight。
        /// </summary>
        private void CancelHeightAnimation()
        {
            bool wasAnimating = _collapseAnim.Cancel();
            // 先读动画当前帧的值：移除时钟后 DP 会掉回很久以前的本地值（40 或展开高度），
            // 连点 / hover 打断就会「闪一下」。钉住中间态，新动画从当前可见高度平滑接续
            // （与 mac applyCollapsed 取 startH = frame.height 同口径）。
            double current = wasAnimating ? Height : 0;
            MinHeight = PartitionSections.HeaderHeight;
            BeginAnimation(HeightProperty, null);
            if (wasAnimating) Height = current;
        }

        /// <summary>模型变更后的统一收尾：落盘 + 通知宿主刷新顶栏与标题栏。</summary>
        private void AfterModelChanged()
        {
            _config.Save();
            RefreshChrome();
            Host?.OnPartitionStateChanged();
        }

    }
}
