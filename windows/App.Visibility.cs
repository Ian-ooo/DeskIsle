using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Threading;
using System.Windows;
using System.Windows.Forms;
using System.Windows.Interop;
using System.Windows.Threading;
using DeskIsle.Controls;
using DeskIsle.Models;
using DeskIsle.Native;
using DeskIsle.Services;
using DeskIsle.Views;
using Application = System.Windows.Application;

namespace DeskIsle
{
    public partial class App : Application
    {
        // MARK: - 显隐 / 锁定 / 顶栏 / 对齐

        /// <summary>
        /// 「显示 / 隐藏分区」：只作用于**指定显示器**上的分区（默认 = 光标所在屏）。
        /// 多屏下每屏独立控制，互不影响。
        /// </summary>
        public void ToggleGhostMode(System.Windows.Forms.Screen? target = null)
        {
            var screen = MonitorService.PrimaryScreen();
            _ = target;
            var sid = MonitorService.DeviceIdOf(screen);
            _config.ToggleScreenHidden(sid);
            bool hidden = _config.IsScreenHidden(sid);

            foreach (var win in _partitionWindows)
            {
                if (win.ScreenId != sid) continue;   // 只处理本屏分区
                if (hidden) win.FadeOut(120);
                else
                {
                    // 「显示本屏」是更强的意图：本屏里被单独关闭的分区也一起恢复，
                    // 否则用户会看到「点了显示，还是有分区不出现」。
                    _config.SetPartitionHidden(win.Model.Id, false);
                    win.FadeIn(120);
                }
            }
            OnPartitionHiddenChanged();
            _topBarWindows.TryGetValue(sid, out var bar);
            bar?.UpdateState();
        }

        /// <summary>
        /// 「锁定分区位置」：只作用于**指定显示器**上的分区（默认 = 光标所在屏）。
        /// 多显示器下每屏独立锁定，互不影响。
        /// </summary>
        public void ToggleScreenLock(System.Windows.Forms.Screen? target = null)
        {
            var screen = MonitorService.PrimaryScreen();
            _ = target;
            var sid = MonitorService.DeviceIdOf(screen);
            bool locked = !_config.IsScreenLocked(sid);
            _config.SetScreenLocked(sid, locked);

            // 屏幕锁定改变了所有分区的可动状态 → 标题栏的压暗与提示语都要跟着变
            RefreshPartitionChrome();
            UpdateAllTopBars();
        }

        public void ToggleTopBarVisibility()
        {
            var screen = MonitorService.PrimaryScreen();
            SetTopBarVisibility(!_config.ShowTopBarFor(MonitorService.DeviceIdOf(screen)), screen);
        }

        /// <summary>
        /// 显示 / 隐藏主屏顶部导航栏。传入的屏幕不是主屏时直接忽略。
        /// </summary>
        public void SetTopBarVisibility(bool visible, System.Windows.Forms.Screen? target = null)
        {
            var primary = MonitorService.PrimaryScreen();
            var screen = target ?? primary;
            if (!string.Equals(MonitorService.DeviceIdOf(screen), MonitorService.DeviceIdOf(primary),
                    StringComparison.OrdinalIgnoreCase))
                return;
            var sid = MonitorService.DeviceIdOf(screen);
            // 新旧边距差就是分区该平移的量：隐藏 = 16-76 = -60（上移），显示 = +60。
            // ⚠️ 必须在改配置的前后各取一次，别写死 —— 与 mac visualTopMargin 同口径。
            double oldTop = _config.ShowTopBarFor(sid) ? 76.0 : 16.0;
            _config.SetShowTopBarFor(sid, visible);
            double newTop = visible ? 76.0 : 16.0;

            if (visible)
            {
                if (!_topBarWindows.TryGetValue(sid, out var bar))
                {
                    bar = CreateTopBar(screen);
                    _topBarWindows[sid] = bar;
                }
                bar.Show();
            }
            else if (_topBarWindows.TryGetValue(sid, out var existing))
            {
                existing.Close();
                _topBarWindows.Remove(sid);
            }
            // 整屏所有分区一致平移同一 delta（保住用户摆好的相对布局）。
            // 不能只调 EnsurePartitionsInBounds：PositionKeepingGap 带保间距逻辑，
            // 只有贴底的高分区会被单独上移 —— 正是「只有最左侧分区动」的根因。
            ShiftPartitionsForTopBar(screen, sid, newTop - oldTop);
            UpdateAllTopBars();
            _config.Save();
        }

        /// <summary>
        /// 顶栏显隐时把目标屏的全部分区沿 y 一致平移。与 mac shiftPartitions 同源，
        /// 用 LayoutEngine.TopBarShift 夹进新边距下的工作区（折叠按 40 显示高）。
        /// </summary>
        private void ShiftPartitionsForTopBar(System.Windows.Forms.Screen screen, string sid, double delta)
        {
            if (Math.Abs(delta) < 0.5) return;
            var onScreen = _partitionWindows.Where(w => w.ScreenId == sid).ToList();
            System.Windows.Rect workArea;
            try { workArea = MonitorService.WorkingAreaDIP(screen, onScreen.FirstOrDefault()); }
            catch { workArea = SystemParameters.WorkArea; }
            double top = _config.ShowTopBarFor(sid) ? 76.0 : 16.0;

            foreach (var win in onScreen)
            {
                var model = win.Model;
                double relY = win.Top - workArea.Top;
                double h = model.IsCollapsed ? PartitionMetrics.HeaderHeight : (model.Height > 0 ? model.Height : 300);
                double newRelY = LayoutEngine.TopBarShift(relY, delta, top, workArea.Height, h);
                double newTop = workArea.Top + newRelY;
                if (Math.Abs(newTop - win.Top) < 1.0) continue;
                win.Top = newTop;
                model.Y = (int)Math.Round(newTop);
            }
        }

        /// <summary>
        /// 分区排版对齐。**只重排指定显示器上**的分区（默认 = 光标所在屏），
        /// 其他显示器上的分区保持原位不动 —— 多屏下每屏独立排版。
        ///
        /// 与 mac 的 `align(mode:onScreenID:)` / Electron 的 `alignPartitions` 一致：
        /// **不跳过锁定分区**。这是一条显式的整屏排版命令，若把锁定项挑出去，
        /// 剩下的分区会按「含锁定项」的序号落位 → 留下空洞甚至互相叠压，比不排还难看。
        /// 锁定防的是**手滑拖动**，不是「用户主动点重新排版」。
        /// </summary>
        public void AlignPartitions(string mode, System.Windows.Forms.Screen? target = null)
        {
            var screen = MonitorService.PrimaryScreen();
            _ = target;
            var sid = MonitorService.DeviceIdOf(screen);

            // 记录主屏的对齐模式（写在 alignModeByScreen）
            _config.SetAlignModeFor(sid, mode);

            // 只取本屏分区（以窗口当前所在显示器归类）。
            // 读序必须是配置顺序：按窗口枚举顺序会跟着 Z 序变，同一次对齐每次结果不同。
            var onScreen = _partitionWindows.Where(w => w.ScreenId == sid).ToList();
            if (onScreen.Count == 0)
            {
                UpdateAllTopBars();
                return;
            }
            var byId = new Dictionary<string, PartitionWindow>();
            foreach (var w in onScreen)
            {
                if (!byId.ContainsKey(w.Model.Id)) byId[w.Model.Id] = w;
            }
            var localModels = new List<Models.PartitionModel>();
            foreach (var model in _config.Partitions)
            {
                if (!byId.TryGetValue(model.Id, out var win)) continue;
                UseVisibleSize(win);
                localModels.Add(win.Model);
                byId.Remove(model.Id);
            }
            foreach (var win in byId.Values)
            {
                UseVisibleSize(win);
                localModels.Add(win.Model);
            }
            // 先停掉上一次对齐留下的位移动画，否则锚点窗口的 Left 与像素矩形对不上，
            // 工作区原点会偏一块屏。
            foreach (var win in onScreen) win.CancelMoveAnimation();

            // 坐标基准 = **本屏工作区**（逻辑单位），不再是主屏的 SystemParameters.WorkArea
            var workArea = MonitorService.WorkingAreaDIP(screen, onScreen[0]);
            // 依据顶栏可见性计算视觉顶部边距：上方留白 16px + 顶栏 44px + 导航栏底部与顶层分区距离 16px = 76.0px
            // 顶部边距按**本屏**是否显示顶栏计算
            double topMargin = _config.ShowTopBarFor(sid) ? 76.0 : 16.0;

            var coords = LayoutEngine.CalculateLayout(
                mode, localModels, workArea.Width, workArea.Height,
                topMargin, LayoutEngine.BottomInset, _config.MaxColumns, _config.TopHeightOrder);

            foreach (var win in onScreen)
            {
                if (coords.TryGetValue(win.Model.Id, out var pt))
                {
                    win.PlaceForAlign(
                        Math.Round(workArea.Left + pt.X),
                        Math.Round(workArea.Top + pt.Y));
                }
            }
            _config.Save();
            UpdateAllTopBars();
        }

        /// <summary>
        /// 排版按窗口此刻的真实宽高，不按模型里可能偏小的数字。
        /// 模型偏小、窗口被最小高度撑大时，列间距按小尺寸算，窗口会叠在一起。
        /// 折叠态只同步宽度：高度仍记展开尺寸，占位由折叠高度 40 负责。
        /// </summary>
        private static void UseVisibleSize(PartitionWindow win)
        {
            if (win.ActualWidth > 1)
                win.Model.Width = win.ActualWidth;
            if (!win.Model.IsCollapsed && win.ActualHeight > 1)
                win.Model.Height = win.ActualHeight;
        }

        /// <summary>
        /// 「重新对齐分区」：用**目标屏自己的对齐模式**重排（每屏独立设置），
        /// 默认 = 光标所在屏。与 mac 的 `realign(onScreenID:)` 同源。
        /// </summary>
        public void RealignPartitions(System.Windows.Forms.Screen? target = null)
        {
            var screen = MonitorService.PrimaryScreen();
            _ = target;
            var sid = MonitorService.DeviceIdOf(screen);
            AlignPartitions(_config.AlignModeFor(sid), screen);
        }

        /// <summary>
        /// 「所有分区自适应高度」：只作用于**指定显示器**上的分区（默认 = 光标所在屏）。
        /// 多显示器下每屏独立，其他屏的分区保持原样 —— 与 mac 的 `autoFitAll(onScreenID:)` 同源。
        /// 锁定的分区跳过，最后汇总提示一次。
        ///
        /// ⚠️ 只调高度、宽度一律不动（「自适应宽高」已移除，AutoFit 也无 resetWidth 参数）。
        /// 只在这个入口「只调高度」；标题栏「自适应**宽高**」按钮与双击右下角仍照旧重置宽度。
        /// </summary>
        public void AutoFitAllPartitions(System.Windows.Forms.Screen? target = null)
        {
            _ = target;
            var sid = MonitorService.DeviceIdOf(MonitorService.PrimaryScreen());

            int skipped = 0, changed = 0;
            foreach (var win in _partitionWindows.Where(w => w.ScreenId == sid))
            {
                if (win.IsLockedHere) { skipped++; continue; }
                win.AutoFit(silent: true);
                changed++;
            }
            _config.Save();
            RefreshPartitionChrome();

            if (changed == 0 && skipped == 0)
            {
                ToastWindow.ShowToast("本屏还没有分区",
                    "先把光标移到有分区的那块屏，或新建一个分区", warn: false);
                return;
            }
            NoteSkippedLocked(skipped, "自适应高度");
        }

        /// <summary>
        /// 批量 / 全局操作里被锁定的分区**静默跳过**，只提示一次总数 ——
        /// 逐个弹提示会把界面刷屏，用户反而看不清到底哪些没生效。
        /// 与 mac 的 `noteSkippedLocked` 措辞一致。
        /// </summary>
        private void NoteSkippedLocked(int count, string action)
        {
            if (count <= 0) return;
            ToastWindow.ShowToast($"已跳过 {count} 个锁定分区",
                $"解锁后才会{action}", warn: false);
        }

    }
}
