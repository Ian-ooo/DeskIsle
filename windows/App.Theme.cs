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
        // MARK: - 界面主题（Windows 专属皮肤层）

        private DispatcherTimer? _themeCheckTimer;

        private void ApplyThemeAtStartup()
        {
            ThemeManager.ApplyFromMode(_config.ThemeMode);
            ThemeManager.Changed += OnThemeChanged;
        }

        /// <summary>用户从设置面板 / 托盘改主题：写入配置并立即应用。</summary>
        public void SetThemeMode(string mode)
        {
            _config.SetThemeMode(mode);
            ThemeManager.ApplyFromMode(_config.ThemeMode);
            RefreshThemeSurfaces();
        }

        /// <summary>
        /// Windows 在「设置 → 个性化 → 颜色」里改深浅色时会广播 WM_SETTINGCHANGE
        /// （lParam = ImmersiveColorSet）并触发 UserPreferenceChanged。两条路径都收，
        /// 用 250ms 合并抖动，避免过渡期连发十几次把界面刷闪。
        /// </summary>
        private void OnUserPreferenceChanged(object sender, Microsoft.Win32.UserPreferenceChangedEventArgs e)
        {
            if (e.Category is not (Microsoft.Win32.UserPreferenceCategory.General
                                   or Microsoft.Win32.UserPreferenceCategory.VisualStyle)) return;
            Dispatcher.Invoke(ScheduleThemeCheck);
        }

        private void HandleThemeSettingChange()
        {
            Dispatcher.Invoke(ScheduleThemeCheck);
        }

        private void ScheduleThemeCheck()
        {
            _themeCheckTimer ??= new DispatcherTimer(DispatcherPriority.Normal)
            {
                Interval = TimeSpan.FromMilliseconds(250)
            };
            if (!_themeCheckTimer.IsEnabled)
            {
                _themeCheckTimer.Tick += (_, _) =>
                {
                    _themeCheckTimer.Stop();
                    ThemeManager.RefreshFromSystem();
                };
            }
            _themeCheckTimer.Stop();
            _themeCheckTimer.Start();
        }

        private void OnThemeChanged()
        {
            if (!Dispatcher.CheckAccess()) { Dispatcher.Invoke(OnThemeChanged); return; }
            RefreshThemeSurfaces();
        }

        /// <summary>
        /// 主题切换后的代码后台补刷：XAML 已经靠 DynamicResource 自动换色，
        /// 这里只处理代码里算出来的颜色（分区卡片底色、标题色、DWM 背景材质）。
        /// </summary>
        private void RefreshThemeSurfaces()
        {
            foreach (var win in _partitionWindows) win.RefreshThemeColors();
            UpdateAllTopBars();
            SyncTrayMenuState();
        }

        /// <summary>系统锁屏 / 注销：所有设了密码的分区立即重新遮挡（与 mac screenDidLock 同口径）。</summary>
        private void OnSessionSwitch(object? sender, Microsoft.Win32.SessionSwitchEventArgs e)
        {
            if (e.Reason is Microsoft.Win32.SessionSwitchReason.SessionLock
                or Microsoft.Win32.SessionSwitchReason.SessionLogoff
                or Microsoft.Win32.SessionSwitchReason.RemoteDisconnect)
            {
                PasscodeState.Instance.LockAll();
            }
        }

        /// <summary>
        /// 是否处于「睡眠 → 唤醒」周期（与 mac <c>wakeSettlePending</c> 同口径）。
        /// 休眠一开始就置位，让唤醒过渡里的中间态 frame 走稳定确认；
        /// 用户主动换分辨率时 DisplaySettingsChanged 到达的 bounds 已是最终值，
        /// 一步换算摆窗到位，消除「先适配宽高、再跳到物理宽高」的过渡态。
        /// </summary>
        private bool _wakeSettlePending;

        private void OnPowerModeChanged(object? sender, Microsoft.Win32.PowerModeChangedEventArgs e)
        {
            if (e.Mode == Microsoft.Win32.PowerModes.Suspend)
            {
                // 睡眠一开始就置位：覆盖「显示设置事件早于 Resume 到达」的时序
                _wakeSettlePending = true;
                PasscodeState.Instance.LockAll();
                // 系统休眠：修剪全局搜索目录缓存，并主动回收工作集内存
                GlobalSearchWindow.InvalidateDirectoryCache();
                try
                {
                    GC.Collect(2, GCCollectionMode.Forced, false);
                    GC.WaitForPendingFinalizers();
                }
                catch { }
            }
            else if (e.Mode == Microsoft.Win32.PowerModes.Resume)
            {
                // 唤醒后系统可能自行改过窗口几何；「显示器几何没变」时重摆逻辑不会触发
                // —— 表现就是开屏后分区大小变了。这里无条件按配置复原一次（位置 + 尺寸）。
                // 显示握手需要时间，延后 2.5s；后续档位变化交给 HandleScreenGeometryChange 的
                // 稳定确认兜底（同一份规则，见 ScreenFrameSettler）。
                var timer = new DispatcherTimer(DispatcherPriority.Normal) { Interval = TimeSpan.FromSeconds(2.5) };
                timer.Tick += (_, _) =>
                {
                    timer.Stop();
                    ForceReassertAllPartitions();
                };
                timer.Start();
            }
        }

        /// <summary>
        /// 按配置无条件复原所有**归属屏在线**的分区（位置 + 尺寸）。唤醒路径专用。
        /// 寄放中（归属屏离线）的分区不动 —— 它们不在自己屏的坐标系里。
        /// </summary>
        private void ForceReassertAllPartitions()
        {
            MonitorService.InvalidateKeyCache();
            foreach (var win in _partitionWindows)
            {
                var key = win.Model.ScreenKey;
                if (string.IsNullOrEmpty(key)) continue;
                if (MonitorService.ScreenFromStableKey(key) == null) continue;
                win.SyncGeometryFromModel();
            }
            EnsurePartitionsInBounds();
        }

        /// <summary>
        /// 显示器设置变化后：同屏几何变了就把分区按配置摆回去，清理已拔掉显示器的隐藏态，
        /// 并按新集合重建顶栏，保证每块屏有且只有一个顶栏。
        ///
        /// ⚠️ **不在这里清理按屏设置（对齐模式 / 锁定 / 顶栏显隐）**——mac 端踩过的坑：
        /// 屏幕事件到达时外接屏可能还没枚举完，一刀清掉会把用户设置抹掉且不可恢复。
        /// 屏归属现在用稳定键（<see cref="MonitorService.StableKeyOf"/>），过期键留着无害
        /// （解析不到屏的分区只是暂时寄放，不会误判）。
        /// </summary>
        private void OnDisplaySettingsChanged(object? sender, EventArgs e)
        {
            Dispatcher.Invoke(() =>
            {
                // DeviceName 会被复用给另一块屏 → 稳定键缓存必须先作废
                MonitorService.InvalidateKeyCache();
                // 两条路径分开（与 mac screenParametersChanged 同口径，根治「先变再适配」）：
                // · 唤醒周期：bounds 可能是握手中间态，必须等两帧一致才落盘。
                // · 用户主动换分辨率 / 插拔：bounds 已是最终值，一步换算摆窗到位。
                HandleScreenGeometryChange(forceSettled: !_wakeSettlePending);
            });
        }

        /// <summary>各显示器**确认稳定**的 bounds（键 = 稳定键），「同屏换分辨率」的判定基准。</summary>
        private readonly Dictionary<string, System.Drawing.Rectangle> _lastScreenBounds =
            new(StringComparer.OrdinalIgnoreCase);

        /// <summary>
        /// 上一次观察到的各屏 bounds（含**过渡态**）。唤醒 / 缩放切换时
        /// <c>DisplaySettingsChanged</c> 会在过渡期连发多次、几何先报中间态，
        /// 拿中间态当新分辨率重映射并落盘会把尺寸永久改坏（高度只缩不放）。
        /// 只有「连续两次观察一致」才认账 —— 见 <see cref="ScreenFrameSettler"/>。
        /// </summary>
        private readonly Dictionary<string, System.Drawing.Rectangle> _lastObservedBounds =
            new(StringComparer.OrdinalIgnoreCase);

        /// <summary>帧稳定确认定时器：怀疑换档后隔 2.0s 再观察一次，两次一致才动手。</summary>
        private DispatcherTimer? _screenConfirmTimer;

        /// <summary>密码空闲自动锁巡检（1s），与 mac PasscodeState 的 Timer 同口径。</summary>
        private DispatcherTimer? _passcodeAutoTimer;

        /// <summary>
        /// 两次观察的最小间隔。盖过过渡期最坏时延（EDID 握手 ~1.8s）：取 2.0s 后，
        /// 中间态即使短暂稳定也会在真实档位到达后被识别成「仍在变」而继续推迟。
        /// 代价：真实换分辨率最多晚 ~2.5s 生效。
        /// </summary>
        private static readonly TimeSpan ScreenConfirmDelay = TimeSpan.FromMilliseconds(2000);

        /// <summary>登记当前各屏 bounds 作为比较基线（启动 / 重建分区后调用）。</summary>
        private void RegisterScreenBounds()
        {
            _lastScreenBounds.Clear();
            _lastObservedBounds.Clear();
            foreach (var s in MonitorService.AllScreens())
            {
                var key = MonitorService.StableKeyOf(s);
                _lastScreenBounds[key] = s.Bounds;
                _lastObservedBounds[key] = s.Bounds;
            }
        }

        /// <summary>
        /// 屏幕几何变化后的统一入口（显示设置变化 / 确认定时器回调）。
        ///
        /// **先判稳定再动手**：过渡期一个字节都不写，只安排下一次观察。
        /// 与 mac <c>AppDelegate.performScreenStabilizationAndHeal</c> 的 1.5/1.6 同口径
        /// （规则本体见 <see cref="ScreenFrameSettler"/>）。
        /// </summary>
        private void HandleScreenGeometryChange(bool forceSettled = false)
        {
            var current = new Dictionary<string, System.Drawing.Rectangle>(StringComparer.OrdinalIgnoreCase);
            foreach (var s in MonitorService.AllScreens())
                current[MonitorService.StableKeyOf(s)] = s.Bounds;

            // 已消失的屏从两份记录里剔除，防陈旧条目
            foreach (var k in _lastScreenBounds.Keys.Where(k => !current.ContainsKey(k)).ToList())
                _lastScreenBounds.Remove(k);
            foreach (var k in _lastObservedBounds.Keys.Where(k => !current.ContainsKey(k)).ToList())
                _lastObservedBounds.Remove(k);

            // 首次（基线为空）：只登记基线，不做任何变更
            if (_lastScreenBounds.Count == 0)
            {
                RegisterScreenBounds();
                return;
            }

            var decision = ScreenFrameSettler.Decide(_lastScreenBounds, _lastObservedBounds, current);

            // 上次观察 = 本次（含首次建立）
            _lastObservedBounds.Clear();
            foreach (var pair in current) _lastObservedBounds[pair.Key] = pair.Value;

            if (decision.ChangedKeys.Count == 0)
            {
                // 几何没变：主动换档路径下唤醒已稳定，可以解除标记
                if (forceSettled) _wakeSettlePending = false;
                return;
            }

            // 主动换档：当前 bounds 是最终值，跳过「连续两帧一致」，直接把
            // stable→current 当确认对；唤醒：仍在过渡就推迟（EDID 中间态）。
            if (forceSettled && decision.Transitioning)
            {
                decision.Transitioning = false;
                foreach (var k in decision.ChangedKeys)
                    if (_lastScreenBounds.TryGetValue(k, out var old) && current.TryGetValue(k, out var now))
                        decision.Confirmed[k] = (old, now);
            }

            if (decision.Transitioning)
            {
                // 还在过渡：只登记、推迟确认；重映射/夹取/落盘一律不做
                ScheduleScreenConfirm();
                return;
            }

            // 唤醒过渡彻底结束，解除标记
            _wakeSettlePending = false;

            // 宽度是「屏幕」的函数：缩放档位切换后标准列宽跟着变 —— 预设宽的分区
            // 重映射到新屏宽（自定义宽度不动），越界高度收敛。必须在重摆之前做，
            // 否则重摆用的 Model.X/Y 还是旧列宽下的值。
            // 此刻基线仍是**旧值**（确认后才由 RePlace 里的 RegisterScreenBounds 采纳），
            // 所以重映射拿到的 old 是真正的换档前几何，而不是某个中间态。
            ScaleSizesForConfirmedResizes(decision.Confirmed);
            // 同屏换分辨率 / 缩放（稳定键没变但 bounds 变了）：Windows 会自行挪窗口，
            // 这里按配置坐标把该屏分区摆回去（配置坐标由拖动实时回写，永远最新）。
            // 其内部末尾的 RegisterScreenBounds 会把基线采纳为当前几何。
            RePlacePartitionsOnResizedScreens();
            var alive = MonitorService.AliveDeviceIds();
            _config.PruneHiddenScreens(alive);
            EnsurePartitionsInBounds();
            RebuildTopBars();
            UpdateAllTopBars();
        }

        /// <summary>安排一次帧稳定确认（2.0s 后再观察；重复调用只重新计时）。</summary>
        private void ScheduleScreenConfirm()
        {
            _screenConfirmTimer ??= new DispatcherTimer(DispatcherPriority.Normal)
            {
                Interval = ScreenConfirmDelay,
            };
            if (!_screenConfirmTimer.IsEnabled)
            {
                _screenConfirmTimer.Tick += (_, _) =>
                {
                    _screenConfirmTimer.Stop();
                    HandleScreenGeometryChange();
                };
                _screenConfirmTimer.Start();
            }
            else
            {
                // 重新计时：过渡期每来一次事件就顺延，直到几何真的不动
                _screenConfirmTimer.Stop();
                _screenConfirmTimer.Start();
            }
        }

        /// <summary>
        /// 同屏换分辨率 / 缩放后按配置坐标重摆分区（mac 的 5750eaf 修复）。
        ///
        /// 自愈的越界纠正只管「跑出屏幕」的分区；系统在分辨率变化时把窗口挪到
        /// 它认为合适的位置后**都还在屏内** → 没有任何东西把它们摆回去，
        /// 表现为「分区整体漂移」。这里对比每块屏前后 bounds，变了就把该屏上
        /// 的分区按 Model.X/Y（最新配置值）重摆，交给随后的
        /// <see cref="EnsurePartitionsInBounds"/> 做必要的越界收拢。
        /// </summary>
        private void RePlacePartitionsOnResizedScreens()
        {
            var current = new Dictionary<string, System.Drawing.Rectangle>(StringComparer.OrdinalIgnoreCase);
            foreach (var s in MonitorService.AllScreens())
                current[MonitorService.StableKeyOf(s)] = s.Bounds;

            foreach (var win in _partitionWindows)
            {
                var key = win.Model.ScreenKey;
                if (string.IsNullOrEmpty(key)) continue;
                if (!_lastScreenBounds.TryGetValue(key, out var last)) continue;
                if (!current.TryGetValue(key, out var now)) continue;
                if (last == now) continue;

                win.Left = win.Model.X;
                win.Top = win.Model.Y;
            }
            RegisterScreenBounds();
        }

        /// <summary>
        /// 同屏换缩放档位确认后，按「玻璃上物理毫米不变」等比换算**所有**分区
        /// （含用户拖出的自定义宽度）—— 与 mac <c>renormalizeSizesAfterResize</c> 同口径。
        ///
        /// 旧口径（黄金值档位重映射，且跳过 IsCustomWidth）已废弃：连续等比换算下，
        /// 用户拖出的宽度也必须跟着缩放，否则它在玻璃上的物理尺寸会缩水。
        /// 高度越界收敛保留（只缩不放）；基线随后推进到当前逻辑尺寸，避免重复换算。
        /// </summary>
        private void ScaleSizesForConfirmedResizes(
            IReadOnlyDictionary<string, (System.Drawing.Rectangle Old, System.Drawing.Rectangle New)> confirmed)
        {
            if (confirmed.Count == 0) return;
            var changed = false;

            foreach (var win in _partitionWindows)
            {
                var model = win.Model;
                var key = model.ScreenKey;
                if (string.IsNullOrEmpty(key) || !confirmed.TryGetValue(key, out var pair)) continue;

                var scr = MonitorService.ScreenFromStableKey(key);
                if (scr == null) continue;
                var waDev = scr.WorkingArea;
                var waDip = MonitorService.WorkingAreaDIP(scr, win);
                if (waDev.Width <= 0 || waDip.Width <= 0 || waDev.Height <= 0 || waDip.Height <= 0) continue;
                double dipPerDevice = waDip.Width / waDev.Width;

                // 旧逻辑尺寸优先取落盘基线（DIP）：这样「设备像素没变、只有缩放档位变了」
                // （100%→125%）也能算出正确比例；没有基线才退回旧设备帧 × 当前比例。
                var stored = _config.LogicalSizeFor(key);
                double oldW = stored?.Width ?? pair.Old.Width * dipPerDevice;
                double oldH = stored?.Height ?? pair.Old.Height * dipPerDevice;
                double newW = pair.New.Width * dipPerDevice;
                double newH = pair.New.Height * dipPerDevice;

                var frame = new PhysicalGeometryScale.Frame(model.X, model.Y, model.Width, model.Height);
                var scaled = PhysicalGeometryScale.ScaleFrame(frame, oldW, oldH, newW, newH);
                if (scaled.HasValue)
                {
                    model.X = Math.Round(scaled.Value.X, MidpointRounding.AwayFromZero);
                    model.Y = Math.Round(scaled.Value.Y, MidpointRounding.AwayFromZero);
                    model.Width = Math.Round(scaled.Value.Width, MidpointRounding.AwayFromZero);
                    model.Height = Math.Round(scaled.Value.Height, MidpointRounding.AwayFromZero);
                    changed = true;
                }

                // 高度越界收敛（只缩不放：档位变大不主动拉高窗口）。
                // 放在等比换算之后，避免拿被夹过的高度再乘一次比例。
                double maxH = waDip.Bottom - model.Y;
                if (maxH > 0 && model.Height > maxH)
                {
                    model.Height = Math.Max(PartitionMetrics.HeaderHeight, Math.Round(maxH));
                    changed = true;
                }
            }

            // 即使某块屏没有分区，也要把基线推进到当前几何（与 mac syncLogicalSizeBaselines 同口径）。
            // 用这块屏上的任一分区窗口做 DPI 锚点；一块都没有时无法换算 DIP，留到下次再记。
            foreach (var kv in confirmed)
            {
                var anchor = _partitionWindows.FirstOrDefault(w =>
                    string.Equals(w.Model.ScreenKey, kv.Key, StringComparison.OrdinalIgnoreCase));
                if (anchor == null) continue;
                var scr = MonitorService.ScreenFromStableKey(kv.Key);
                if (scr == null) continue;
                var waDev = scr.WorkingArea;
                var waDip = MonitorService.WorkingAreaDIP(scr, anchor);
                if (waDev.Width <= 0 || waDip.Width <= 0 || waDev.Height <= 0 || waDip.Height <= 0) continue;
                double dipPerDevice = waDip.Width / waDev.Width;
                _config.SetLogicalSizeFor(kv.Key,
                    kv.Value.New.Width * dipPerDevice, kv.Value.New.Height * dipPerDevice);
                changed = true;
            }

            if (changed) _config.Save();
        }

        /// <summary>
        /// 冷启动口径：重启后缩放档位可能变了而没有任何事件可听。用落盘的
        /// <c>logicalSizeByScreen</c> 基线判断并做同样的等比换算，再登记新基线。
        /// 与 mac 的 <c>syncLogicalSizeBaselines(allowPartitionScale: true)</c> 对齐。
        /// </summary>
        private void RenormalizeStaleSizesAtLaunch()
        {
            var changed = false;
            // 同屏有多个分区时，必须全部用**同一份旧基线**换算；
            // 边算边写基线会让第二个分区拿到新基线而漏算。
            var record = new Dictionary<string, (double Width, double Height)>(StringComparer.OrdinalIgnoreCase);

            foreach (var win in _partitionWindows)
            {
                var model = win.Model;
                var key = model.ScreenKey;
                if (string.IsNullOrEmpty(key)) continue;
                var scr = MonitorService.ScreenFromStableKey(key);
                if (scr == null) continue;
                var waDev = scr.WorkingArea;
                var waDip = MonitorService.WorkingAreaDIP(scr, win);
                if (waDev.Width <= 0 || waDip.Width <= 0 || waDev.Height <= 0 || waDip.Height <= 0) continue;
                double dipPerDevice = waDip.Width / waDev.Width;
                double currentW = scr.Bounds.Width * dipPerDevice;
                double currentH = scr.Bounds.Height * dipPerDevice;

                var stored = _config.LogicalSizeFor(key);
                var decision = PhysicalGeometryScale.DecideBaseline(
                    stored?.Width, stored?.Height, currentW, currentH);

                if (decision.ScalePartitions && stored.HasValue)
                {
                    var frame = new PhysicalGeometryScale.Frame(model.X, model.Y, model.Width, model.Height);
                    var scaled = PhysicalGeometryScale.ScaleFrame(
                        frame, stored.Value.Width, stored.Value.Height, currentW, currentH);
                    if (scaled.HasValue)
                    {
                        model.X = Math.Round(scaled.Value.X, MidpointRounding.AwayFromZero);
                        model.Y = Math.Round(scaled.Value.Y, MidpointRounding.AwayFromZero);
                        model.Width = Math.Round(scaled.Value.Width, MidpointRounding.AwayFromZero);
                        model.Height = Math.Round(scaled.Value.Height, MidpointRounding.AwayFromZero);
                        changed = true;
                    }
                }

                // 高度越界收敛：关机前在大屏上自适应的高分区，开机遇上更矮的档位会整体悬在屏外。
                // 放在等比换算之后，避免拿被夹过的高度再乘一次比例。
                double maxH = waDip.Bottom - model.Y;
                if (maxH > 0 && model.Height > maxH)
                {
                    model.Height = Math.Max(PartitionMetrics.HeaderHeight, Math.Round(maxH));
                    changed = true;
                }

                if (decision.RecordBaseline) record[key] = (currentW, currentH);
            }

            foreach (var kv in record)
            {
                _config.SetLogicalSizeFor(kv.Key, kv.Value.Width, kv.Value.Height);
                changed = true;
            }
            if (changed) _config.Save();
        }

        /// <summary>
        /// 分辨率/显示器断开变化后，把跑到屏幕外的分区弹性拉回来（只纠正越界，不动正常分区）。
        ///
        /// ⚠️ **归属解析只信 <see cref="PartitionModel.ScreenKey"/>（稳定键）**：
        /// 旧字段 <c>screenId</c>（DeviceName）仅作兼容回退。找不到归属屏时**只临时寄放
        /// 主屏显示，绝不改写归属、不落盘坐标** —— mac 端踩过的坑：静默改挂主屏会把
        /// 外接屏的归属永久坐实，屏幕回来后布局再也回不去了。
        /// </summary>
        private void EnsurePartitionsInBounds()
        {
            var primaryScreen = MonitorService.PrimaryScreen();

            foreach (var win in _partitionWindows)
            {
                var model = win.Model;
                // 归属解析：screenKey 优先（跨重启稳定），screenId 回退（仅同会话可靠）
                var target = MonitorService.ScreenFromStableKey(model.ScreenKey)
                             ?? MonitorService.ScreenFromDeviceId(model.ScreenId ?? string.Empty);
                bool parked = target == null;   // 归属屏不在线（拔掉 / 还没枚举出来）
                var screen = target ?? primaryScreen;

                if (!parked)
                {
                    // 幂等迁移：旧配置只有 screenId，能对上当前在线屏就补齐稳定键。
                    // 只有分区坐标确实落在该屏工作区附近才补 —— 重启后 DeviceName 重排时
                    // 「碰巧同号」的另一块屏不该被坐实成归属。
                    if (string.IsNullOrEmpty(model.ScreenKey)
                        && PositionNearScreen(model, MonitorService.WorkingAreaDIP(screen, win)))
                    {
                        model.ScreenKey = MonitorService.StableKeyOf(screen);
                    }
                    // 运行时字段同步：供排查与旧读取器使用（不做归属决策）
                    var liveId = MonitorService.DeviceIdOf(screen);
                    if (model.ScreenId != liveId) model.ScreenId = liveId;
                }

                Rect workArea;
                try { workArea = MonitorService.WorkingAreaDIP(screen, win); }
                catch { workArea = SystemParameters.WorkArea; }

                // 与对齐、与 Mac visualTopMargin 同一口径：有顶栏 76，没顶栏 24。
                string? sid = string.IsNullOrEmpty(win.ScreenId) ? model.ScreenId : win.ScreenId;
                double topMargin = _config.ShowTopBarFor(sid) ? 76.0 : 16.0;
                double w = model.Width > 0 ? model.Width : 260;
                double h = model.IsCollapsed ? 44 : (model.Height > 0 ? model.Height : 300);

                double curX = win.Left;
                double curY = win.Top;
                var others = _partitionWindows
                    .Where(o => !ReferenceEquals(o, win) && o.Model.ScreenId == model.ScreenId)
                    .Select(o => (
                        X: o.Left - workArea.Left,
                        Y: o.Top - workArea.Top,
                        W: o.Width,
                        H: o.Model.IsCollapsed ? PartitionMetrics.HeaderHeight : o.Height))
                    .ToList();
                // 贴底上移会挤掉与上一个分区的间距；窗口仍能完整留在工作区内时保住 Gap。
                var placed = LayoutEngine.PositionKeepingGap(
                    curX - workArea.Left, curY - workArea.Top, w, h,
                    workArea.Width, workArea.Height,
                    topMargin, others);
                double newX = workArea.Left + placed.X;
                double newY = workArea.Top + placed.Y;

                if (Math.Abs(newX - curX) > 1.0 || Math.Abs(newY - curY) > 1.0)
                {
                    win.Left = newX;
                    win.Top = newY;
                    // 寄放态：只挪窗口显示位置，**不把寄放坐标写进 Model** ——
                    // 归属屏回来时才能按原坐标归位
                    if (!parked)
                    {
                        model.X = (int)Math.Round(newX);
                        model.Y = (int)Math.Round(newY);
                    }
                }
            }

            _config.Save();
        }

        /// <summary>分区的存储位置是否落在某屏工作区附近（±160 逻辑单位的宽容差）。</summary>
        private static bool PositionNearScreen(PartitionModel model, Rect workArea)
        {
            if (model.Width <= 0 || model.Height <= 0) return false;
            const double slack = 160.0;
            return model.X + model.Width > workArea.Left - slack
                   && model.X < workArea.Right + slack
                   && model.Y + Math.Min(model.Height, 200.0) > workArea.Top - slack
                   && model.Y < workArea.Bottom + slack;
        }

    }
}
