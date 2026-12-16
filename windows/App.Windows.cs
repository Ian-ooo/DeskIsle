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
        // MARK: - 窗口构建

        private void InitWindows()
        {
            // 1. 初始化顶部导航栏 —— 每台显示器一个
            RebuildTopBars();

            // 2. 初始化各分区窗口
            RebuildPartitionWindows();

            // 2.5 缩放档位跨重启变化没有事件可听：启动时按预设表归一陈旧宽度
            //（364 只生于 1920 的屏，开机变 1680 就该回到 316）。窗口已建好（DPI 锚点可用），
            // 必须在登记屏幕基线之前。
            RenormalizeStaleSizesAtLaunch();

            // 3. 登记屏幕基线 + 首轮越界收拢（启动时窗口可能被系统挪过 / 归属屏缺席需寄放）
            RegisterScreenBounds();
            EnsurePartitionsInBounds();

            // 4. 「全屏应用前置时让位」守卫（Windows 特有：没有 Space 概念，Topmost 窗口会盖住全屏应用）
            _fullScreenGuard = new FullScreenGuard(
                isScreenHidden: sid => _config.IsScreenHidden(sid),
                setPartitionsVisible: SetPartitionsVisibleForScreen);
            _fullScreenGuard.Start();
        }

        private FullScreenGuard? _fullScreenGuard;

        /// <summary>
        /// 淡入 / 淡出某一屏的分区（供全屏守卫调用，与「手动显隐」走同一套动画）。
        /// </summary>
        private void SetPartitionsVisibleForScreen(string screenId, bool visible)
        {
            foreach (var win in _partitionWindows)
            {
                if (win.ScreenId != screenId) continue;
                if (visible) win.FadeIn(120);
                else win.FadeOut(120);
            }
        }

        /// <summary>
        /// 按当前显示器集合重建顶栏：每屏一个实例，各顶栏只控制本屏分区。
        /// 顶栏回调统一按「该顶栏所属显示器」路由。
        /// </summary>
        private void RebuildTopBars()
        {
            foreach (var tb in _topBarWindows.Values)
            {
                tb.Close();
            }
            _topBarWindows.Clear();

            foreach (var screen in MonitorService.AllScreens())
            {
                var sid = MonitorService.DeviceIdOf(screen);
                // 每块显示器按**自己的**显隐设置决定是否创建顶栏
                if (!_config.ShowTopBarFor(sid)) continue;
                var bar = CreateTopBar(screen);
                bar.Show();
                _topBarWindows[sid] = bar;
            }
        }

        /// <summary>为指定显示器创建一个顶栏，回调统一按「该顶栏所属显示器」路由。</summary>
        private TopBarWindow CreateTopBar(System.Windows.Forms.Screen screen)
        {
            return new TopBarWindow(
                screen,
                _config,
                onNewPartition: () => OpenNewPartitionDialog(screen),
                onToggleGhost: () => ToggleGhostMode(screen),
                onAlign: mode => AlignPartitions(mode, screen),
                onOpenSettings: OpenSettingsDialog,
                onHideTopBar: () => SetTopBarVisibility(false, screen),
                onQuit: QuitApp
            );
        }

        private void RebuildPartitionWindows()
        {
            foreach (var win in _partitionWindows)
            {
                win.Close();
            }
            _partitionWindows.Clear();

            foreach (var model in _config.Partitions)
            {
                var win = new PartitionWindow(model, _config);
                // 先建立窗口句柄，才能查到它落在哪块显示器上（未显示时按 Left/Top 判定所在屏）
                _ = new WindowInteropHelper(win).EnsureHandle();
                // 旧配置迁移：缺少所属显示器时按当前位置补上（运行时字段）。
                // 稳定键只补「坐标确实落在该屏上」的 —— 重启后 DeviceName 重排时，
                // 分区坐标可能指向的是另一块屏，碰巧同号不该被坐实成归属。
                if (string.IsNullOrEmpty(model.ScreenId))
                {
                    model.ScreenId = MonitorService.DeviceIdOf(win.CurrentScreen);
                }
                if (string.IsNullOrEmpty(model.ScreenKey))
                {
                    var scr = win.CurrentScreen;
                    if (PositionNearScreen(model, MonitorService.WorkingAreaDIP(scr, win)))
                    {
                        model.ScreenKey = MonitorService.StableKeyOf(scr);
                    }
                }
                _partitionWindows.Add(win);
                // 按分区所在显示器的显隐态决定是否显示（多屏下每屏独立）；
                // 被标题栏「关闭」单独隐藏的分区也保持隐藏。
                if (!_config.IsScreenHidden(win.ScreenId) && !_config.IsPartitionHidden(model.Id))
                {
                    win.Show();
                }
            }
            RefreshPartitionChrome();
        }

        /// <summary>刷新所有显示器上的顶栏状态（显隐 / 锁定 / 对齐高亮）。</summary>
        private void UpdateAllTopBars()
        {
            foreach (var tb in _topBarWindows.Values) tb.UpdateState();
        }

        /// <summary>刷新所有分区窗口的标题栏（锁定压暗 / 标题 / 折叠态）。</summary>
        private void RefreshPartitionChrome()
        {
            foreach (var win in _partitionWindows) win.RefreshChrome();
        }

    }
}
