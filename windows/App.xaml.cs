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
        private Mutex? _singleInstanceMutex;
        private Config _config = null!;
        private readonly List<PartitionWindow> _partitionWindows = new();
        /// <summary>
        /// 每台显示器一个顶栏（键 = 显示器 DeviceName）。
        /// 多显示器下各屏顶栏只控制本屏分区（显隐 / 对齐 / 新建），互不干扰。
        /// </summary>
        private readonly Dictionary<string, TopBarWindow> _topBarWindows = new();
        private NotifyIcon? _notifyIcon;
        private ContextMenuStrip? _trayMenu;
        private ToolStripMenuItem? _presetMenu;
        private ToolStripMenuItem? _searchMenuItem;
        /// <summary>托盘「界面主题」子菜单的三项，键 = 规范值 system/light/dark。</summary>
        private readonly Dictionary<string, ToolStripMenuItem> _themeModeItems = new();
        private ToolStripMenuItem? _showAllMenuItem;
        /// <summary>
        /// 托盘里的「锁定本屏分区位置」。
        /// 保留引用是因为它要显示**勾选态**：顶栏那枚锁定按钮已于 2026-09-30 移除，
        /// 托盘成了唯一入口，若这里也不打勾，用户只能靠「试着拖一下、发现拖不动」
        /// 来反推自己锁没锁 —— 纯负反馈。菜单每次打开都按当前配置重新同步。
        /// </summary>
        private ToolStripMenuItem? _lockMenuItem;
        /// <summary>「分区排版对齐」子菜单里的三个模式项，键 = 模式名（top/left/right）。</summary>
        private readonly Dictionary<string, ToolStripMenuItem> _alignModeItems = new();
        private HotKeyManager? _hotKeyManager;
        /// <summary>承载全局热键的专用消息窗口（**不是**某个顶栏，见 <see cref="InitHotKey"/>）。</summary>
        private HwndSource? _hotkeySource;

        protected override void OnStartup(StartupEventArgs e)
        {
            const string mutexName = "DeskIsle_SingleInstance_Mutex_x64";
            _singleInstanceMutex = new Mutex(true, mutexName, out bool createdNew);
            if (!createdNew)
            {
                System.Windows.MessageBox.Show("DeskIsle 桌岛 已在运行中。", "提示", MessageBoxButton.OK, MessageBoxImage.Information);
                Shutdown();
                return;
            }

            // 全局异常兜底：WPF 默认行为是 UI 线程任何未处理异常都直接终止进程，
            // 且不弹窗、不留痕（用户只看到托盘图标消失）。这里写 crash.log 并
            // Handled=true 保住应用，避免「运行一会儿突然自己退出」。
            DispatcherUnhandledException += OnDispatcherUnhandledException;
            AppDomain.CurrentDomain.UnhandledException += OnUnhandledException;

            base.OnStartup(e);

            // 复制文件时双写系统剪贴板。剪切不走这条（见 FileClipboard.Cut）。
            FileClipboard.SyncToSystem = SystemFileClipboard.WriteFiles;

            _config = new Config();
            // Config 的文件监听回调在线程池线程；把变更通知派发回 UI 线程，
            // 否则订阅者更新顶栏 / 分区背景会跨线程抛异常，后台线程的未处理异常
            // 不弹窗就杀进程 —— 正是「运行一会儿无声退出」的典型形态。
            _config.UiDispatcher = action =>
            {
                if (Dispatcher.CheckAccess()) action();
                else Dispatcher.Invoke(action);
            };
            _config.OnConfigChanged += OnConfigUpdated;

            // 界面主题：先按配置 + 系统应用模式定下来，再建任何窗口。
            // 所有颜色资源是 DynamicResource，因此后续切换不需要重建窗口。
            ApplyThemeAtStartup();

            // 分区密码空闲自动锁：时长从配置读（0=关闭），秒级巡检整机空闲时间。
            PasscodeState.Instance.AutoLockMinutesProvider = () => _config.PasscodeAutoLockMinutes;
            _passcodeAutoTimer = new DispatcherTimer(DispatcherPriority.Normal) { Interval = TimeSpan.FromSeconds(1) };
            _passcodeAutoTimer.Tick += (_, _) => PasscodeState.Instance.Tick();
            _passcodeAutoTimer.Start();

            InitSystemTray();
            InitWindows();
            InitHotKey();


            // 显示器插拔 / 分辨率变化：清理失效的按屏状态并重建顶栏（每屏一个）
            Microsoft.Win32.SystemEvents.DisplaySettingsChanged += OnDisplaySettingsChanged;
            Microsoft.Win32.SystemEvents.PowerModeChanged += OnPowerModeChanged;
            Microsoft.Win32.SystemEvents.SessionSwitch += OnSessionSwitch;
            Microsoft.Win32.SystemEvents.UserPreferenceChanged += OnUserPreferenceChanged;
        }

    }
}
