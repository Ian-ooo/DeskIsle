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
        // MARK: - P3: 120ms 流畅淡入淡出动效与排版平滑位移
        /// <summary>
        /// 显示分区。会取消尚未落地的淡出排期；已经完全可见时直接返回，避免无谓闪一下。
        /// 调用方应无条件调用，不要自己判断 IsVisible —— 那样会漏掉「淡出动画进行中」这半拍。
        /// </summary>
        public void FadeIn(int durationMs = 120)
        {
            if (_fade.CancelPendingHide())
            {
                // 淡出动画还在跑：必须移除它的时钟。否则它会继续把 Opacity 拉到 0，
                // 而 Completed 又因排期已取消不再隐藏 → 窗口「可见但全透明」。
                // 此刻窗口本来就还可见，直接拉回 1.0 即可，不必再淡入一次（会闪）。
                BeginAnimation(OpacityProperty, null);
                Opacity = 1.0;
                Visibility = Visibility.Visible;
                return;
            }

            bool alreadyVisible = Visibility == Visibility.Visible && Opacity >= 0.99;
            Visibility = Visibility.Visible;
            if (alreadyVisible) return;

            var anim = new DoubleAnimation
            {
                From = 0.0,
                To = 1.0,
                Duration = TimeSpan.FromMilliseconds(durationMs),
                EasingFunction = new QuadraticEase { EasingMode = EasingMode.EaseOut }
            };
            BeginAnimation(OpacityProperty, anim);
        }

        /// <summary>隐藏分区（仅 Visibility，不销毁、不改配置）。</summary>
        public void FadeOut(int durationMs = 120, Action? onCompleted = null)
        {
            _fade.BeginHide();
            var anim = new DoubleAnimation
            {
                From = Opacity,
                To = 0.0,
                Duration = TimeSpan.FromMilliseconds(durationMs),
                EasingFunction = new QuadraticEase { EasingMode = EasingMode.EaseIn }
            };
            anim.Completed += (_, _) =>
            {
                if (!_fade.CompleteHide()) return;   // 期间被 FadeIn 取消了
                Visibility = Visibility.Hidden;
                onCompleted?.Invoke();
            };
            BeginAnimation(OpacityProperty, anim);
        }

        /// <summary>
        /// 对齐落位：直接写到目标坐标，并在这一拍里关掉磁吸。
        ///
        /// 以前用 Left/Top 动画。动画每帧都会进 <see cref="OnLocationChanged"/>，
        /// 磁吸按「还在半路的邻居」把窗口吸走，三种对齐看起来都是叠在一起的。
        /// 残留的动画时钟也会在落位之后把窗口再拉回旧位置。
        /// </summary>
        public void CancelMoveAnimation()
        {
            _programmaticMoveCount++;
            try
            {
                BeginAnimation(LeftProperty, null);
                BeginAnimation(TopProperty, null);
            }
            finally
            {
                if (_programmaticMoveCount > 0) _programmaticMoveCount--;
            }
        }

        public void PlaceForAlign(double left, double top)
        {
            _programmaticMoveCount++;
            try
            {
                BeginAnimation(LeftProperty, null);
                BeginAnimation(TopProperty, null);
                Left = left;
                Top = top;
                MonitorService.ClampToPrimary(this);
                Model.X = Left;
                Model.Y = Top;
                var primary = MonitorService.PrimaryScreen();
                Model.ScreenId = MonitorService.DeviceIdOf(primary);
                Model.ScreenKey = MonitorService.StableKeyOf(primary);
            }
            finally
            {
                if (_programmaticMoveCount > 0) _programmaticMoveCount--;
            }
        }

    }
}
