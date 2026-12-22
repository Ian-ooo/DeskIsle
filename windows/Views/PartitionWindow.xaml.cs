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
        private const int ResizeMargin = 8;
        private const int CornerMargin = 14;

        /// <summary>
        /// 可拖着窗口走的标题栏条带高度（与 mac 基线的 <c>PartitionMetrics.headerHeight</c> 对齐）。
        /// 内容区一律不拖 —— 否则会抢走分区内条目的拖拽（把文件拖出去）与文本选择。
        /// </summary>
        private const double HeaderDragHeight = PartitionMetrics.HeaderHeight;

        /// <summary>
        /// 展开态窗口高度 —— 三段式布局**唯一**的高度输入，与 mac 的 <c>config.height</c> 同口径。
        /// A 与 B+C 都按它一次算出固定几何（见 <see cref="ApplySectionGeometry"/>），
        /// 动画期间窗口 Height 变化**不改变**这个值。
        /// </summary>
        private double ExpandedWindowHeight =>
            Math.Max(140.0, Model.Height > 0 ? Model.Height : 200);

        /// <summary>折叠 / 展开 / hover peek 共用的高度动画时长（与 mac PeekMotion.duration 同源）。</summary>
        private static readonly TimeSpan PeekDuration = TimeSpan.FromMilliseconds(280);

        /// <summary>
        /// 锁定态下「暂时用不上」的按钮压暗到这个不透明度。
        /// 用 Opacity 而不是 IsEnabled=false 是刻意的：禁用会连 ToolTip 一起吞掉，
        /// 用户只能看到一个灰按钮、也不知道为什么点不动 —— 而这正是最容易让人
        /// 以为程序坏了的情形。
        /// </summary>
        private const double LockedOpacity = 0.35;

        // 主题色笔刷统一从 ThemeManager 取共享实例：切换深浅色时会原地改色，
        // 不需要重建窗口；这里刻意不再 Freeze（冻结后收不到换色）。
        private static Brush AccentBrush => ThemeManager.Brush("FluentAccentBrush");
        private static Brush AmberBrush => ThemeManager.Brush("AmberBrush");
        private static Brush IdleBrush => ThemeManager.Brush("IdleBrush");

        public PartitionModel Model { get; }
        private readonly Config _config;

        /// <summary>
        /// 目录类分区（portal）当前条目数的取数器，由 <see cref="LoadContentView"/> 注入。
        /// 「自适应高度」必须按**当前实际条目数**定高度；没有它就只能退回写死值，
        /// 表现是「不管文件夹里有多少东西，自适应永远是同一高度」（历史实现就是写死 240）。
        /// </summary>
        private Func<int>? _entryCountProvider;

        private bool _isHoverPeeked;

        /// <summary>
        /// 淡出动画「半拍」状态机。动画期间 Visibility 仍是 Visible、Completed 也还没到，
        /// 只靠 IsVisible 判断的恢复入口会误以为窗口没被隐藏、不调 FadeIn，
        /// 等动画结束又被设回 Hidden —— 表现为「关闭此分区后立刻恢复无效」。
        /// 状态机把三分支（正常隐藏 / 进行中取消 / 已可见）收敛成可断言的纯逻辑，
        /// 见 <see cref="FadeState"/> 与 FadeStateTests。
        /// </summary>
        private readonly FadeState _fade = new();

        /// <summary>
        /// 分区级「正文色」的局部资源覆盖字典。挂在 <c>ContentArea.Resources</c> 上，
        /// 见 <see cref="ApplyCustomTextColor"/>：内容视图里的文字都显式绑定了
        /// DynamicResource，光设继承属性改不动它们。
        /// </summary>
        private readonly ResourceDictionary _textOverride = new();
        private bool _textOverrideAttached;
        private static readonly string[] TextOverrideKeys =
        {
            "TextPrimaryBrush", "TextSecondaryBrush", "TextTertiaryBrush"
        };

        /// <summary>
        /// 折叠 / 展开高度动画的「进行中」状态机：抑制 <see cref="OnSizeChanged"/> 把动画中间
        /// 高度写回配置，并抑制 <see cref="OnLocationChanged"/> 的磁吸。动画每一帧都会进这两个
        /// 事件，不压住会把正在收放的中间高度当最终尺寸落盘。
        ///
        /// ⚠️ 不用裸 bool：<c>BeginAnimation(dp, null)</c> 掐断动画时 WPF 不触发 Completed，
        /// 只在回调里复位会永久卡住。所有掐断点统一走 <see cref="CancelHeightAnimation"/>，
        /// 见 <see cref="CollapseAnimationState"/> 与 CollapseAnimationStateTests。
        /// </summary>
        private readonly CollapseAnimationState _collapseAnim = new();
        private IntPtr _hwnd;

        /// <summary>
        /// 程序重排（AlignPartitions 的动画移动）进行中的引用计数（X / Y 两个动画各计 1）。
        /// 必须抑制磁吸：动画每帧都会触发 LocationChanged，若照常磁吸，
        /// 排版结果会被二次改写成磁吸自己的基准，出现「间隔滞后一个才恢复」。
        /// </summary>
        private int _programmaticMoveCount;
        private bool IsProgrammaticMove => _programmaticMoveCount > 0;

        /// <summary>应用级宿主（跨分区联动、全局配置都挂在它上面）。</summary>
        private static App? Host => Application.Current as App;

        /// <summary>
        /// 分区层级，从高到低与 mac 同一套：钉住 &gt; 点击 &gt; 悬停展开 &gt; 静止。
        /// 钉住走 HWND_TOPMOST；点击是非置顶带里的最前一个；悬停插在点击窗口后面，不得盖过它。
        /// </summary>
        private static readonly List<PartitionWindow> Live = new();
        private static PartitionWindow? _clicked;

        /// <summary>顶层分区上边距：与 App.AlignPartitions / LayoutEngine 保持同一口径</summary>
        private double TopMargin => _config.ShowTopBarFor(ScreenId) ? 76.0 : 16.0;

        /// <summary>本分区窗口当前所在显示器（分区被拖到哪块屏就归属哪块屏）。</summary>
        public System.Windows.Forms.Screen CurrentScreen => MonitorService.ScreenOf(this);

        /// <summary>本分区所属显示器的标识（DeviceName）。</summary>
        public string ScreenId => MonitorService.DeviceIdOf(CurrentScreen);

        /// <summary>
        /// 判断「本屏是否被锁定」时用哪个屏标识。
        /// 窗口句柄还没建立时（构造函数阶段）<see cref="ScreenId"/> 会回退到**主屏**，
        /// 在副屏上会错判；这时改用配置里记下的归属屏。
        /// </summary>
        private string LockScreenId =>
            _hwnd == IntPtr.Zero && !string.IsNullOrEmpty(Model.ScreenId) ? Model.ScreenId! : ScreenId;

        /// <summary>本屏是否被「锁定分区位置」（多显示器下每屏独立）。</summary>
        private bool ScreenLocked => _config.IsScreenLocked(LockScreenId);

        /// <summary>本分区是否处于「动不了」的状态 —— 分区自身锁定，或本屏被锁定。</summary>
        public bool IsLockedHere => Model.IsLocked || ScreenLocked;

        /// <summary>
        /// 本分区所在显示器的工作区（WPF 逻辑单位）。
        /// 多显示器下吸附 / 越界校正都必须以它为基准，不能用 SystemParameters.WorkArea（恒为主屏）。
        /// </summary>
        public Rect CurrentWorkArea => MonitorService.WorkingAreaDIP(CurrentScreen, this);

        public PartitionWindow(PartitionModel model, Config config)
        {
            InitializeComponent();
            Model = model;
            _config = config;

            Left = model.X;
            Top = model.Y;
            Width = model.Width > 0 ? model.Width : LayoutEngine.DefaultPartitionWidth;
            Height = model.IsCollapsed ? PartitionMetrics.HeaderHeight : (model.Height > 0 ? model.Height : 200);

            LoadContentView();
            ApplySectionGeometry();             // A / B+C 按展开态高度一次定死（三段式口径）
            ApplyCardBackground();              // 分区背景不透明度（全局设置）
            RefreshChrome();
            ApplyMinHeight();                   // 缩放下限跟随「分区最小高度」（句柄就绪后会再刷一次）
            _config.OnConfigChanged += ApplyCardBackground;
            // 密码遮挡：解锁态由会话状态机驱动，变了就刷新遮挡层。
            PasscodeState.Instance.Changed += OnPasscodeChanged;
            // 分区窗口会被整批关闭重建（导入配置、显示器变化），不退订就会累积
            // 一堆已死窗口的事件订阅，每重建一次多一份。
            Live.Add(this);
            Closed += (_, _) => {
                _config.OnConfigChanged -= ApplyCardBackground;
                PasscodeState.Instance.Changed -= OnPasscodeChanged;
                Live.Remove(this);
                if (ReferenceEquals(_clicked, this)) _clicked = null;
            };

            Loaded += OnLoaded;
            LocationChanged += OnLocationChanged;
            SizeChanged += OnSizeChanged;
            // 裁切窗口自己的尺寸变化：高度动画每帧都会进，用来逐帧更新圆角 Clip 与固定几何的宽度。
            RevealWindow.SizeChanged += OnRevealWindowSizeChanged;
        }

        private void OnLoaded(object sender, RoutedEventArgs e)
        {
            _hwnd = new WindowInteropHelper(this).Handle;
            var source = HwndSource.FromHwnd(_hwnd);
            source?.AddHook(WndProc);

            Win32.ApplyAcrylic(_hwnd);
            UpdateWindowLevel();

            PreviewMouseDown += (_, _) => ActivateAsNormalWindow();
            PreviewMouseRightButtonDown += (_, _) => ActivateAsNormalWindow();
            Deactivated += (_, _) => DeactivateToDesktop();

            // 句柄就绪后屏归属才是准的，这里刷一次以修正「构造阶段按主屏算出来的锁定态」
            RefreshChrome();
            ApplyMinHeight();                   // 按真实所在屏重算一次缩放下限
        }

        /// <summary>
        /// 应用「全局设置 → 分区背景不透明度」到卡片底色。
        /// 用主题 CardBaseBrush 的 RGB + 全局滑杆的 alpha 合成纯色刷。
        /// ⚠️ 这会覆盖 XAML 里 CardBorder.Background 的 DynamicResource CardBackgroundBrush，
        /// 所以主题色板自身带的 alpha（深色 #DD / 浅色 #EE）对分区卡片不生效，仅顶栏/设置面板用得到。
        /// 默认 alpha 现为 0.95（见 WindowsTheme.DefaultPartitionBgOpacity）—— 分层窗口没有
        /// Acrylic 模糊兜底，旧值 0.6 会把亮蓝壁纸上的桌面图标/文件名透进正文。
        /// 由 Config.OnConfigChanged 触发，拖动滑条时可实时刷新所有分区窗口。
        /// </summary>
        private void ApplyCardBackground()
        {
            var st = Model.Style;

            // 背景色：per-partition 可配，缺省沿用历史的 #1C1C22（Windows 端卡片底色）。
            // ⚠️ 这里的「底色」与 mac 不同 —— mac 叠的是纯黑，Windows 叠的是深灰蓝，两端 historical 观感要保住。
            // 圆角 / 模糊 / 不透明度三个滑杆已从设置面板移除：圆角固定默认 16、不透明度只跟随全局，
            // 老配置里残留的 per-partition 覆盖一律忽略。
            // 没设自定义底色时按当前主题取卡片基色（深色 #1C1C22 / 浅色 #F9F9F9）。
            Color baseColor = ParseHexColor(st?.BgColor, ThemeManager.Color("CardBaseBrush"));
            var opacity = PartitionLook.ClampBgOpacity(_config.PartitionBgOpacity);
            CardBorder.Background = new SolidColorBrush(Color.FromArgb(
                (byte)Math.Round(opacity * 255), baseColor.R, baseColor.G, baseColor.B));

            CardBorder.CornerRadius = new CornerRadius(PartitionLook.DefaultCornerRadius);

            ApplyBackdrop();
        }

        /// <summary>
        /// 应用模糊档位到 DWM 系统背景。句柄没就绪时跳过 —— <see cref="OnLoaded"/> 里会再调一次。
        ///
        /// ⚠️ 实测结论（亮蓝壁纸 5 档对比）：本窗口是 <c>AllowsTransparency=True</c> 的**分层窗口**，
        /// DWM 的 Mica/Acrylic 系统材质在这类窗口上**并不真正生效、没有系统模糊兜底** ——
        /// 桌面图标是「清晰」透出的而不是「模糊」的。所以卡片背景（见 ApplyCardBackground）
        /// 是唯一遮挡层，视觉上不要指望这里。调用保留是为了未来若改用非分层窗口模型时不必重接。
        /// </summary>
        private void ApplyBackdrop()
        {
            if (_hwnd == IntPtr.Zero) return;
            // 模糊档位固定默认（滑杆已移除，忽略老配置里的分区级覆盖）。
            // 深色用 Acrylic、浅色用 Mica —— 与 Win11 设置 / 文件资源管理器的材质一致。
            int backdrop = BackdropFor(PartitionLook.TierFor(PartitionLook.DefaultBlurAmount));
            if (backdrop != Win32.DWMSBT_NONE)
                backdrop = ThemeManager.CurrentKind == WindowsThemeKind.Dark
                    ? Win32.DWMSBT_TRANSIENTWINDOW
                    : Win32.DWMSBT_MAINWINDOW;
            Win32.ApplyBackdrop(_hwnd, backdrop);
        }

        /// <summary>
        /// 档位 → Windows 的 DWM 系统背景类型。
        ///
        /// ⚠️ 本端特有的映射：DWM 只有三档（无 / Mica / Acrylic），而 mac 的 Material 与
        /// Electron 的 CSS blur 是四档 —— Thin 与 Regular 在 Windows 上只能落到同一种
        /// （Acrylic，最强的那档）。这是平台能力差异，不是漏实现。
        /// </summary>
        private static int BackdropFor(PartitionLook.BlurTier tier) => tier switch
        {
            PartitionLook.BlurTier.None => Win32.DWMSBT_NONE,
            PartitionLook.BlurTier.UltraThin => Win32.DWMSBT_MAINWINDOW,   // Mica
            _ => Win32.DWMSBT_TRANSIENTWINDOW                              // Acrylic（Thin / Regular）
        };

        /// <summary>
        /// 解析 <c>#RRGGBB</c> / <c>#AARRGGBB</c> 形式的色值；parse 失败一律返回 fallback ——
        /// 用户手输的 hex 可能是随便打的（少一位、中文符号），这里绝不能抛到 UI 外面去。
        /// </summary>
        private static Color ParseHexColor(string? hex, Color fallback)
        {
            if (string.IsNullOrWhiteSpace(hex)) return fallback;
            var s = hex.Trim().TrimStart('#');
            if (s.Length != 6 && s.Length != 8) return fallback;
            try
            {
                if (s.Length == 6) s = "FF" + s;   // 补齐 alpha
                return Color.FromArgb(
                    Convert.ToByte(s.Substring(0, 2), 16),
                    Convert.ToByte(s.Substring(2, 2), 16),
                    Convert.ToByte(s.Substring(4, 2), 16),
                    Convert.ToByte(s.Substring(6, 2), 16));
            }
            catch
            {
                return fallback;
            }
        }

        private void LoadContentView()
        {
            switch (Model.Type)
            {
                case "portal":
                    var portal = new PortalView();
                    portal.BindData(Model, () => _config.Save());
                    ContentHost.Content = portal;
                    _entryCountProvider = () => portal.EntryCount;
                    break;
                case "notes":
                    var notes = new NotesView();
                    notes.BindData(Model, () => _config.Save());
                    ContentHost.Content = notes;
                    break;
                case "todo":
                    var todo = new TodoView();
                    todo.BindData(Model, () => { _config.Save(); RefreshChrome(); });
                    ContentHost.Content = todo;
                    break;
                case "invoice":
                    var invoice = new InvoiceView();
                    invoice.BindData(Model, () => { _config.Save(); RefreshChrome(); });
                    ContentHost.Content = invoice;
                    _entryCountProvider = () => invoice.VisibleCount;
                    break;
                default:
                    ContentHost.Content = new System.Windows.Controls.Grid();
                    break;
            }
        }

        public void UpdateWindowLevel()
        {
            if (_hwnd == IntPtr.Zero) return;

            if (Model.IsAlwaysOnTop)
            {
                Topmost = true;
                Win32.SetWindowPos(_hwnd, Win32.HWND_TOPMOST, 0, 0, 0, 0, Win32.SWP_NOMOVE | Win32.SWP_NOSIZE | Win32.SWP_NOACTIVATE);
            }
            else
            {
                Topmost = false;
                Win32.SetWindowPos(_hwnd, Win32.HWND_BOTTOM, 0, 0, 0, 0, Win32.SWP_NOMOVE | Win32.SWP_NOSIZE | Win32.SWP_NOACTIVATE);
            }
        }

        public void ActivateAsNormalWindow()
        {
            _clicked = this;
            if (_hwnd == IntPtr.Zero) return;
            foreach (var w in Live)
            {
                if (!ReferenceEquals(w, this)) w.DeactivateToDesktop();
            }
            // 钉住留在 TOPMOST 带的最前；未钉住抬到非置顶带的最前，仍低于全部钉住分区。
            var after = Model.IsAlwaysOnTop ? Win32.HWND_TOPMOST : Win32.HWND_TOP;
            Win32.SetWindowPos(_hwnd, after, 0, 0, 0, 0, Win32.SWP_NOMOVE | Win32.SWP_NOSIZE);
            Activate();
        }

        public void DeactivateToDesktop()
        {
            if (Model.IsAlwaysOnTop) return;
            if (ReferenceEquals(_clicked, this)) _clicked = null;
            if (_hwnd == IntPtr.Zero) return;
            Win32.SetWindowPos(_hwnd, Win32.HWND_BOTTOM, 0, 0, 0, 0, Win32.SWP_NOMOVE | Win32.SWP_NOSIZE | Win32.SWP_NOACTIVATE);
        }

        /// <summary>
        /// 悬停抬层：插在点击窗口后面。没有点击窗口时才到非置顶带的最前。
        /// 不激活，不抢焦点。钉住的分区不改层级。
        /// </summary>
        public void RaiseForHoverPeek()
        {
            if (Model.IsAlwaysOnTop || _hwnd == IntPtr.Zero) return;
            if (ReferenceEquals(_clicked, this)) return;
            var anchor = _clicked;
            if (anchor != null && !ReferenceEquals(anchor, this)
                && !anchor.Model.IsAlwaysOnTop && anchor._hwnd != IntPtr.Zero)
            {
                Win32.SetWindowPos(_hwnd, anchor._hwnd, 0, 0, 0, 0,
                    Win32.SWP_NOMOVE | Win32.SWP_NOSIZE | Win32.SWP_NOACTIVATE);
            }
            else
            {
                Win32.SetWindowPos(_hwnd, Win32.HWND_TOP, 0, 0, 0, 0,
                    Win32.SWP_NOMOVE | Win32.SWP_NOSIZE | Win32.SWP_NOACTIVATE);
            }
        }

        /// <summary>
        /// 悬停结束：这块若仍是点击选中的，留在点击层；否则回静止层。钉住的不动。
        /// </summary>
        public void RestoreAfterHoverPeek()
        {
            if (Model.IsAlwaysOnTop || _hwnd == IntPtr.Zero) return;
            if (ReferenceEquals(_clicked, this))
            {
                Win32.SetWindowPos(_hwnd, Win32.HWND_TOP, 0, 0, 0, 0,
                    Win32.SWP_NOMOVE | Win32.SWP_NOSIZE | Win32.SWP_NOACTIVATE);
            }
            else
            {
                DeactivateToDesktop();
            }
        }

        /// <summary>光标是否已经落在 z 序更前的另一块分区上。用屏幕像素矩形，避免缩放比换算偏掉。</summary>
        private bool CoveredByFrontPartition()
        {
            if (_hwnd == IntPtr.Zero) return false;
            if (!Win32.GetCursorPos(out var pt)) return false;
            var hwnd = _hwnd;
            while (true)
            {
                hwnd = Win32.GetWindow(hwnd, Win32.GW_HWNDPREV);
                if (hwnd == IntPtr.Zero) return false;
                var other = Live.FirstOrDefault(w => w._hwnd == hwnd);
                if (other == null) continue;
                if (!Win32.GetWindowRect(other._hwnd, out var rect)) continue;
                if (pt.X >= rect.Left && pt.X < rect.Right && pt.Y >= rect.Top && pt.Y < rect.Bottom)
                    return true;
            }
        }

    }
}
