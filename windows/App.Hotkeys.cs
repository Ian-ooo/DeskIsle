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
        // MARK: - 全局热键

        /// <summary>
        /// 初始化全局热键。
        ///
        /// **关键点：不复用某块屏的顶栏作为消息窗口。**
        /// 顶栏会在「显示器插拔 / 分辨率变化」时被整批关闭重建，
        /// 挂在它上面的热键会随窗口句柄一起失效 —— 现象就是
        /// 「改完分辨率后，快捷键再也没反应了」，而且没有任何报错。
        /// 这里专门造一个不可见的 1×1 消息窗口，生命周期与进程一致。
        /// </summary>
        private void InitHotKey()
        {
            _hotkeySource = CreateHotkeySource();
            if (_hotkeySource == null)
            {
                System.Diagnostics.Debug.WriteLine("[DeskIsle] 无法创建热键消息窗口，全局快捷键不可用");
                return;
            }

            _hotKeyManager = new HotKeyManager();
            _hotKeyManager.Initialize(_hotkeySource);
            // 这个 1×1 消息窗口生命周期与进程一致，正好用来收系统主题广播。
            _hotkeySource.AddHook(OnSystemMessage);

            // 槽位分派：与 mac 端 EventHotKeyID.id = 1 / 2 一一对应。
            // 新增热键必须用新槽位 id 并在 HotKeyManager 里加分支，
            // 否则两个热键会互相顶掉（同一个 id 只有一个注册生效）。
            _hotKeyManager.SetCallback(HotKeyManager.SlotToggleHide,
                () => Dispatcher.Invoke(new Action(() => ToggleGhostMode())));
            _hotKeyManager.SetCallback(HotKeyManager.SlotGlobalSearch,
                () => Dispatcher.Invoke(new Action(OpenGlobalSearch)));

            ApplyHotkeySettings();
        }

        /// <summary>WM_SETTINGCHANGE：ImmersiveColorSet 是 Win10/11 深浅色切换的广播。</summary>
        private IntPtr OnSystemMessage(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
        {
            if (msg == 0x001A)
            {
                var section = System.Runtime.InteropServices.Marshal.PtrToStringUni(lParam);
                if (string.Equals(section, "ImmersiveColorSet", StringComparison.OrdinalIgnoreCase))
                    HandleThemeSettingChange();
            }
            return IntPtr.Zero;
        }

        private HwndSource? CreateHotkeySource()
        {
            try
            {
                var parameters = new HwndSourceParameters("DeskIsleHotkeySink")
                {
                    PositionX = -4000,
                    PositionY = -4000,
                    Width = 1,
                    Height = 1,
                    WindowStyle = Win32.WS_POPUP,
                    ExtendedWindowStyle = Win32.WS_EX_TOOLWINDOW | Win32.WS_EX_NOACTIVATE
                };
                return new HwndSource(parameters);
            }
            catch (Exception ex)
            {
                System.Diagnostics.Debug.WriteLine($"[DeskIsle] HwndSource 创建失败：{ex.Message}");
            }

            // 退路：借用任意一个已存在的顶栏窗口（旧实现的做法）。
            // 它有「顶栏重建后失效」的毛病，但总好过快捷键完全不可用。
            var bar = _topBarWindows.Values.FirstOrDefault();
            if (bar == null) return null;
            var handle = new WindowInteropHelper(bar).EnsureHandle();
            return HwndSource.FromHwnd(handle);
        }

        /// <summary>
        /// 按配置重新注册两个全局热键。
        /// 设置面板里改完快捷键后必须调用它 —— 否则改的只是配置文件，
        /// 实际生效的仍是启动时那一次注册（这正是修复前的历史缺陷）。
        /// </summary>
        public void ApplyHotkeySettings()
        {
            if (_hotKeyManager == null) return;

            RegisterHotkeySlot(HotKeyManager.SlotToggleHide, _config.GlobalHotkey, "显示 / 隐藏分区");
            RegisterHotkeySlot(HotKeyManager.SlotGlobalSearch, _config.SearchHotkey, "全局搜索");
            UpdateSearchShortcutDisplay();
        }

        private void RegisterHotkeySlot(int slot, string text, string label)
        {
            if (_hotKeyManager == null) return;

            string other = slot == HotKeyManager.SlotToggleHide ? _config.SearchHotkey : _config.GlobalHotkey;
            if (HotkeyParser.IsSameCombo(text, other))
            {
                // 同一个组合只会投给先注册的那个，后注册的静默失效 ——
                // 与其让用户以为「设了没用」，不如当场说清。
                ToastWindow.ShowToast($"{label}热键与另一个热键重复：{text}",
                    "请到「全局设置 → 热键与交互」改成不同的组合", warn: true, durationMs: 2800);
                return;
            }

            if (!HotkeyParser.TryParse(text, out uint modifiers, out uint virtualKey))
            {
                ToastWindow.ShowToast($"{label}热键「{text}」无法识别",
                    "请到「全局设置 → 热键与交互」重新录制（至少要带一个修饰键）", warn: true, durationMs: 2800);
                return;
            }

            if (!_hotKeyManager.Register(slot, modifiers, virtualKey))
            {
                ToastWindow.ShowToast($"{label}热键 {HotkeyParser.Describe(modifiers, virtualKey)} 注册失败",
                    "该组合可能已被其他程序占用，请换一个", warn: true, durationMs: 2800);
            }
        }

    }
}
