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
        // MARK: - 拖拽磁吸与尺寸联动
        private int _keepOnPrimaryDepth;

        /// <summary>拖出主屏时拉回来。改 Left/Top 会重入本事件，用深度挡住。</summary>
        private void KeepOnPrimary()
        {
            _keepOnPrimaryDepth++;
            try { MonitorService.ClampToPrimary(this); }
            finally { _keepOnPrimaryDepth--; }
        }

        private void OnLocationChanged(object? sender, EventArgs e)
        {
            if (_keepOnPrimaryDepth > 0) return;
            // 锁定不只是「不让拖」：程序重排（对齐 / 应用布局预设）同样不该动它
            if (IsLockedHere) return;

            // 程序重排（动画移动）/ 折叠动画期间跳过磁吸：排版/收放结果不应被磁吸二次改写
            if (_config.EdgeSnapping && !IsProgrammaticMove && !_collapseAnim.IsAnimating
                && !Keyboard.Modifiers.HasFlag(ModifierKeys.Alt))
            {
                // 以「本分区所在显示器」的工作区做边缘吸附（原用主屏工作区，副屏上会吸错位置）
                var workArea = CurrentWorkArea;
                var (snappedX, snappedY) = SnappingManager.Snap(
                    Model.Id, Left, Top, Width, Height, _config.Partitions, workArea, TopMargin);
                Left = snappedX;
                Top = snappedY;
            }

            KeepOnPrimary();
            Model.X = Left;
            Model.Y = Top;
            var primary = MonitorService.PrimaryScreen();
            Model.ScreenId = MonitorService.DeviceIdOf(primary);
            Model.ScreenKey = MonitorService.StableKeyOf(primary);
            _config.Save();
        }

        private void OnSizeChanged(object sender, SizeChangedEventArgs e)
        {
            // 折叠动画每帧都会改 Height：中间高度不能当最终尺寸落盘，否则下次启动停在半路。
            if (!_collapseAnim.IsAnimating && !Model.IsCollapsed && !_isHoverPeeked)
            {
                // 用户拖拽缩放 = 宽度固定。程序化 setSize（自适应/预设/折叠）总是先把
                // Model.Width 同步成目标值再改 Width，事件触发时两者相等 → 不会误标。
                if (Math.Abs(Model.Width - Width) > 0.5) Model.IsCustomWidth = true;
                Model.Width = Width;
                Model.Height = Height;
                _config.Save();
                // 用户拖拽定稿后展开态高度可能变了 → 固定几何按新高度重算一次。
                // 动画期间不进这个分支，因此 B+C 不会被逐帧重排（三段式口径第 2 条）。
                if (Math.Abs(SectionsRoot.Height
                             - PartitionSections.SectionsHeight(ExpandedWindowHeight)) > 0.5)
                    ApplySectionGeometry();
            }
        }

        /// <summary>
        /// 该点是否压在指定元素（及其子孙）上。
        ///
        /// 用于把「标题栏可拖区」里的控件挑出来：它们需要自己收鼠标事件，
        /// 不能被 <c>HTCAPTION</c> 吞掉。
        /// </summary>
        private bool IsOverElement(Point clientPoint, FrameworkElement element)
        {
            if (element == null) return false;
            HitTestResult? hit;
            try { hit = VisualTreeHelper.HitTest(this, clientPoint); }
            catch { return false; }   // 点在窗口外 / 视觉树还没建好：按「可拖」处理，不至于拖不动
            for (DependencyObject? d = hit?.VisualHit; d != null; d = VisualTreeHelper.GetParent(d))
            {
                if (ReferenceEquals(d, element)) return true;
                if (ReferenceEquals(d, this)) break;
            }
            return false;
        }

    }
}
