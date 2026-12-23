using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Automation;
using DeskIsle.Models;
using DeskIsle.Services;

namespace DeskIsle.Views
{
    /// <summary>
    /// 单个分区的设置面板（对齐 mac 端「分区标题栏 ⚙ → 分区设置」）。
    ///
    /// 引入它的原因很直接：Windows 版此前**没有**分区级设置入口 ——
    /// 尺寸只能靠在窗口边缘拖动、或在全局设置里改「默认高度」，
    /// 而「把某一个分区精确设成 360×220」这件事在三端里只有 Windows 做不到。
    ///
    /// 用纯代码构建、不走 XAML：面板元素全部可枚举，没有 x:Name 与 InitializeComponent。
    /// 按职责拆在同名分部类文件里，仍然是这一个窗口。
    /// </summary>
    public sealed partial class PartitionSettingsDialog : Window
    {
        private const double MinPartitionWidth = 160.0;
        private const double MinPartitionHeight = 140.0;
        private const double SizeStep = 20.0;
        private const int MaxTitleChars = 10;

        private readonly PartitionModel _model;
        private readonly Config _config;
        private readonly Action _onApplied;

        private readonly TextBox _titleBox;
        private readonly TextBox _widthBox;
        private readonly TextBox _heightBox;
        private readonly CheckBox _lockedCheck;
        private readonly CheckBox _pinCheck;
        private readonly CheckBox _collapseCheck;
        private readonly TextBlock _sizeHint;
        private readonly string _icon;

        // ── 密码遮挡（4 位 PIN，隐私遮挡非加密） ─────────────────
        private readonly PinSlotField _pinBox = new PinSlotField();
        /// <summary>第一次输入的 4 位。输满后副标题改成「确认密码」，设置按钮才可点。</summary>
        private string _pinFirst = "";
        private bool _pinConfirming;
        private readonly TextBlock _pinEntrySubtitle = new()
        {
            Text = "新密码",
            FontSize = WinType.Secondary,
            Margin = new Thickness(0, 2, 0, 0),
            TextWrapping = TextWrapping.Wrap,
            Foreground = ThemeManager.Brush("TextTertiaryBrush")
        };
        // 移除密码单独一行，只收当前 PIN。
        private readonly PinSlotField _pinRemoveBox = new PinSlotField();
        private readonly TextBlock _pinHint = MakeHint("");
        // 「确认修改」「忘记密码」都是四字，主按钮按这个宽度对齐，避免修改 / 移除 / 忘记密码长短不一。
        private const double PinActionWidth = 96;
        private readonly Button _pinSetBtn = new Button { Content = "设置", Width = PinActionWidth, Margin = new Thickness(8, 0, 0, 0), IsEnabled = false };
        private readonly Button _pinRemoveBtn = new Button { Content = "移除", Width = PinActionWidth, Margin = new Thickness(8, 0, 0, 0), IsEnabled = false };
        // 未设密码只显示设置行；已设密码后修改、移除、忘记密码各占一行。
        private readonly StackPanel _pinSetGroup = new StackPanel();
        private readonly StackPanel _pinManageGroup = new StackPanel();
        private readonly PinSlotField _changeBox = new PinSlotField();
        private readonly TextBlock _changeSubtitle = new()
        {
            Text = "当前密码",
            FontSize = WinType.Secondary,
            Margin = new Thickness(0, 2, 0, 0),
            TextWrapping = TextWrapping.Wrap,
            Foreground = ThemeManager.Brush("TextTertiaryBrush")
        };
        private readonly Button _changeBtn = new Button { Content = "修改", Width = PinActionWidth, Margin = new Thickness(8, 0, 0, 0), IsEnabled = false };
        private readonly Button _changeCancelBtn = new Button { Content = "取消", Width = 72, Margin = new Thickness(8, 0, 0, 0), Visibility = Visibility.Collapsed };
        private int _changeStep;
        private string _changeFirst = "";
        private bool _changeBusy;
        private readonly PinSlotField _forgotBox = new PinSlotField();
        private readonly TextBlock _forgotSubtitle = new()
        {
            Text = "确认本机身份",
            FontSize = WinType.Secondary,
            Margin = new Thickness(0, 2, 0, 0),
            TextWrapping = TextWrapping.Wrap,
            Foreground = ThemeManager.Brush("TextTertiaryBrush")
        };
        private readonly Button _forgotBtn = new Button { Content = "忘记密码", Width = PinActionWidth, Margin = new Thickness(8, 0, 0, 0) };
        private readonly Button _forgotResetBtn = new Button { Content = "重设", Width = PinActionWidth, Margin = new Thickness(8, 0, 0, 0), IsEnabled = false };
        private readonly Button _forgotCancelBtn = new Button { Content = "取消", Width = 72, Margin = new Thickness(8, 0, 0, 0) };
        private readonly StackPanel _forgotEntry = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center, Visibility = Visibility.Collapsed };
        private int _forgotStep;
        private string _forgotFirst = "";
        private bool _forgotReady;
        private bool _forgotBusy;


        // 默认视图（仅映射文件夹；与 mac 的 usesViewMode 同口径）
        private ComboBox? _viewModeBox;
        private string _invoiceFolder = "";
        private TextBlock? _invoicePathText;

        // ── 外观（分区级样式，覆盖全局） ──────────────────────────
        // ⚠️ 与 mac `PartitionSettingsView` / Electron `PartitionSettingsModal` **同一个六键契约**
        //    （bgColor / bgOpacity / borderRadius / blurAmount / headerColor / textColor），
        //    取值口径与夹取范围都在 `Services/PartitionLook.cs`，改那里三端一起变。
        /// <summary>宽高步进控件的统一宽度（右侧控件列对齐用）。</summary>
        private const double AppearanceControlWidth = 232;
        // 取色行：9 色色板 + 当前色预览 + hex 框。三行（标题色/正文色/背景色）共用同一个控件，
        // 否则就只剩「背景色」一行有色块 —— 曾经的实现正是只给背景色接了色板。
        private const double AppearanceHexWidth = 80;
        private const double AppearanceSwatchSize = 14;
        private const double AppearanceSwatchGap = 3;
        private const double AppearancePreviewWidth = 24;
        private const double AppearancePreviewHeight = 16;

        // 表单输入框统一口径，与 mac 的 FieldStyle 一致（13pt / 内边距 8×5）。
        // 只作用于 MakeTextBox / PIN 框；便签、待办行内编辑、全局搜索另有紧凑字号体系。
        // 与 mac FieldStyle 同源：13pt / 8×5 / 高 30 / 圆角 6（圆角在 App.xaml 模板里取）。
        private const double FieldFontSize = WinType.Field;
        private static readonly Thickness FieldPadding = new Thickness(
            DeskField.PaddingH, DeskField.PaddingV, DeskField.PaddingH, DeskField.PaddingV);

        private readonly TextBox _styleBgBox = MakeTextBox(string.Empty, AppearanceHexWidth, HorizontalAlignment.Center);
        private readonly TextBox _styleHeaderBox = MakeTextBox(string.Empty, AppearanceHexWidth, HorizontalAlignment.Center);
        private readonly TextBox _styleTextColorBox = MakeTextBox(string.Empty, AppearanceHexWidth, HorizontalAlignment.Center);
        // 圆角值 / 模糊度 / 不透明度三个滑杆已移除（极少调整、易把分区调乱）：
        // 渲染层统一用固定默认值，背景不透明度只由全局滑杆控制。配置模型保留这三个字段
        // 仅供读老配置兼容，打开面板加载时清空，保存后死键自然消失。

        /// <summary>
        /// 哪些分区类型谈得上「视图」——与 mac 端 <c>usesViewMode</c> 严格同口径。
        /// 便签与待办是自由排版的容器，本来就没有网格 / 列表之分，给了就是个死开关。
        /// </summary>
        private static bool UsesViewMode(string type) => type == "portal";

        private PartitionSettingsDialog(PartitionModel model, Config config, Action onApplied)
        {
            _model = model;
            _config = config;
            _onApplied = onApplied;

            var (icon, text) = Services.PartitionTitle.Split(model.Title, model.Type);
            _icon = icon;

            Title = "分区设置";
            WindowStyle = WindowStyle.None;
            AllowsTransparency = true;
            Background = Brushes.Transparent;
            ResizeMode = ResizeMode.NoResize;
            ShowInTaskbar = false;
            WindowStartupLocation = WindowStartupLocation.CenterScreen;
            Topmost = true;
            // ⚠️ 不能用 SizeToContent=Height：那样布局测量给 ScrollViewer 的是「无限高度」，
            // ExtentHeight == ViewportHeight ⇒ 滚动条永远不出现，内容一路撑到 MaxHeight 被裁掉，
            // 连底部「完成」都看不见（用户就会觉得「面板滚不动也关不掉」）。
            // 固定窗口高度 + 让 ScrollViewer 占据 * 行，它才有有限视口、才能滚动。
            SizeToContent = SizeToContent.Manual;
            Width = 400;
            Height = 620;
            MaxHeight = Math.Min(720, SystemParameters.WorkArea.Height - 40);
            FontFamily = (FontFamily)Application.Current.Resources["FluentFontFamily"];

            // 无系统标题栏：Esc 必须能退出，否则面板一旦被别的窗口挡住就没有关闭路径。
            PreviewKeyDown += (_, e) =>
            {
                if (e.Key == Key.Escape) { e.Handled = true; Close(); }
            };

            // ── 头部 ───────────────────────────────────────────────
            var headerIcon = new TextBlock
            {
                Text = "\uE713",   // Fluent Settings
                FontFamily = (FontFamily)Application.Current.Resources["FluentIconFont"],
                FontSize = WinType.ModalIcon,
                Foreground = ThemeManager.Brush("FluentAccentBrush"),
                VerticalAlignment = VerticalAlignment.Center,
                Margin = new Thickness(0, 0, 8, 0)
            };
            var titlePanel = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center
            };
            titlePanel.Children.Add(headerIcon);
            titlePanel.Children.Add(new TextBlock
            {
                Text = "分区设置",
                FontSize = WinType.ModalTitle,
                FontWeight = FontWeights.SemiBold,
                Foreground = ThemeManager.Brush("TextPrimaryBrush"),
                VerticalAlignment = VerticalAlignment.Center
            });

            // 右上角关闭：与全局设置面板一致，标题居中、关闭按钮靠右。
            // 底部只有「完成」。内容一旦被裁掉，右上角仍然要能关掉。
            var closeBtn = new Button
            {
                Content = "\uE711",           // Cancel (✕)
                Width = 28,
                Height = 28,
                FontFamily = (FontFamily)Application.Current.Resources["FluentIconFont"],
                FontSize = WinType.IconSmall,
                Foreground = ThemeManager.Brush("TextSecondaryBrush"),
                Background = Brushes.Transparent,
                BorderThickness = new Thickness(0),
                Cursor = Cursors.Hand,
                ToolTip = "关闭 (Esc)",
                HorizontalAlignment = HorizontalAlignment.Right,
                VerticalAlignment = VerticalAlignment.Center
            };
            closeBtn.Click += (_, _) => Close();

            var header = new Grid { Margin = new Thickness(0, 0, 0, 14) };
            header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            Grid.SetColumn(titlePanel, 1);
            Grid.SetColumn(closeBtn, 2);
            header.Children.Add(titlePanel);
            header.Children.Add(closeBtn);

            // ── 命名 ───────────────────────────────────────────────
            _titleBox = MakeTextBox(text, 160);
            _titleBox.MaxLength = MaxTitleChars;

            // ── 宽高设置 ───────────────────────────────────────────
            // 与 mac SettingsModals.swift 的「宽高设置」一致：只有宽度 / 高度两行，
            // 没有「按内容自适应高度」入口（mac 的自适应在分区标题栏，不在设置面板）。
            // 右侧控件整体宽度与外观块（AppearanceControlWidth）一致。
            // 数字居中；宽度交给 Stepper 的 Grid 拉伸列决定，＋ 按钮右缘与其它行控件齐平。
            _widthBox = MakeTextBox(((int)Math.Round(model.Width)).ToString(),
                double.NaN, HorizontalAlignment.Center);
            _heightBox = MakeTextBox(((int)Math.Round(model.Height)).ToString(),
                double.NaN, HorizontalAlignment.Center);
            _widthBox.LostFocus += (_, _) => CommitSize();
            _heightBox.LostFocus += (_, _) => CommitSize();

            // ── 行为 ───────────────────────────────────────────────
            _lockedCheck = MakeCheck("锁定该分区（位置与尺寸）", model.IsLocked);
            _pinCheck = MakeCheck("置顶显示（浮于普通窗口之上）", model.IsAlwaysOnTop);
            _collapseCheck = MakeCheck("折叠该分区", model.IsCollapsed);

            // 尺寸随锁定状态启用 / 禁用：**锁定就该真的锁住尺寸**，
            // 否则从设置面板里还能改宽高，「已锁定」就成了一句空话。
            _lockedCheck.Checked += (_, _) => UpdateSizeEnabled();
            _lockedCheck.Unchecked += (_, _) => UpdateSizeEnabled();

            // ── 默认视图（仅映射文件夹）─────────────────────────
            //
            // 工具条上那枚 ⊞/☰ 按钮**确实能切换**视图并持久化，但它藏在每个分区的
            // 头部按钮里：用户要先知道有这个东西、还得逐个分区去点。
            // mac 的「分区设置 → 默认视图」是同一份 `viewMode` 的另一个入口 ——
            // 这里补的就是它，两处写同一个字段，因此不会互相打架。
            if (UsesViewMode(_model.Type))
            {
                _viewModeBox = new ComboBox
                {
                    Width = 96,
                    Height = 26,
                    // 只认两种取值，写错或空一律按 grid —— 记住的选择在下次打开时
                    // 必须还是那一副样子，不能因为落盘值脏就 jumps 到默认网格。
                    SelectedValuePath = "Tag"
                };
                _viewModeBox.Items.Add(new ComboBoxItem { Content = "网格", Tag = "grid" });
                _viewModeBox.Items.Add(new ComboBoxItem { Content = "列表", Tag = "list" });
                _viewModeBox.SelectedValue = _model.ViewMode == "list" ? "list" : "grid";
            }

            // ── 组装正文 ───────────────────────────────────────────
            // 尺寸提示要随锁定状态变化，因此保住对那个 TextBlock 的引用，
            // 作为「宽高设置」卡片末尾的提示行（与隐私遮挡卡片的 _pinHint 同一模式）。
            _sizeHint = MakeHint("宽 × 高（像素）");

            var body = new StackPanel();
            body.Children.Add(BlockTitle("基本"));
            body.Children.Add(Card(new UIElement[] { Row("名称", "", _titleBox) }));

            if (_model.Type == "invoice")
            {
                _invoiceFolder = _model.FolderPath ?? "";
                _invoicePathText = new TextBlock
                {
                    Text = string.IsNullOrWhiteSpace(_invoiceFolder) ? "（尚未建立归档目录）" : _invoiceFolder,
                    FontSize = WinType.Secondary,
                    TextWrapping = TextWrapping.Wrap,
                    Foreground = ThemeManager.Brush("TextSecondaryBrush")
                };
                var chooseFolder = new Button { Content = "选择…", Padding = new Thickness(8, 2, 8, 2), Margin = new Thickness(8, 0, 0, 0) };
                chooseFolder.Click += (_, _) =>
                {
                    using var fbd = new System.Windows.Forms.FolderBrowserDialog
                    {
                        Description = "选择发票归档文件夹",
                        UseDescriptionForTitle = true,
                        SelectedPath = string.IsNullOrWhiteSpace(_invoiceFolder)
                            ? Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments)
                            : _invoiceFolder
                    };
                    if (fbd.ShowDialog() != System.Windows.Forms.DialogResult.OK) return;
                    _invoiceFolder = fbd.SelectedPath;
                    if (_invoicePathText != null) _invoicePathText.Text = _invoiceFolder;
                };
                var openFolder = new Button { Content = "打开", Padding = new Thickness(8, 2, 8, 2), Margin = new Thickness(8, 0, 0, 0) };
                openFolder.Click += (_, _) =>
                {
                    string folder = _invoiceFolder;
                    if (string.IsNullOrWhiteSpace(folder)) return;
                    try
                    {
                        System.IO.Directory.CreateDirectory(folder);
                        System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(folder) { UseShellExecute = true });
                    }
                    catch { }
                };
                var pathButtons = new StackPanel { Orientation = Orientation.Horizontal };
                pathButtons.Children.Add(chooseFolder);
                pathButtons.Children.Add(openFolder);
                var pathRow = new DockPanel();
                DockPanel.SetDock(pathButtons, Dock.Right);
                pathRow.Children.Add(pathButtons);
                pathRow.Children.Add(_invoicePathText);
                body.Children.Add(BlockTitle("归档位置"));
                body.Children.Add(Card(new UIElement[] { pathRow }));
            }

            body.Children.Add(BlockTitle("宽高设置"));
            body.Children.Add(Card(new UIElement[]
            {
                Row("宽度", "", Stepper(_widthBox, () => StepSize(0, -SizeStep), () => StepSize(0, SizeStep))),
                Row("高度", "", Stepper(_heightBox, () => StepSize(1, -SizeStep), () => StepSize(1, SizeStep))),
                _sizeHint
            }));

            body.Children.Add(BlockTitle("行为"));
            var behaviorItems = new List<UIElement>
            {
                _lockedCheck,
                _pinCheck,
                _collapseCheck
            };
            if (_viewModeBox != null)
            {
                // 放在三个开关之前：这三项是「状态」，而视图是「这个分区长什么样」，
                // 与上方「基本」一脉相承，插到末尾会像是从属于「折叠」。
                behaviorItems.Insert(0, Row("默认视图", "", _viewModeBox));
            }
            body.Children.Add(Card(behaviorItems.ToArray()));

            var appearanceItems = BuildAppearanceBlock();
            if (appearanceItems.Count > 0)
            {
                body.Children.Add(BlockTitle("外观"));
                body.Children.Add(Card(appearanceItems.ToArray()));
            }

            // 隐私遮挡（独立于「完成」：设置 / 移除点击即生效并落盘）
            // 行结构与「基本 / 外观」一致：Row(标题, 副标题, 控件)，不另起一套裸 TextBlock + 输入框。
            int lockMinutes = _config.PasscodeAutoLockMinutes;
            var autoLockRow = Row("自动遮挡", "",
                new TextBlock
                {
                    Text = lockMinutes == 0 ? "关闭" : lockMinutes + " 分钟",
                    FontSize = WinType.Body,
                    Foreground = ThemeManager.Brush("TextPrimaryBrush"),
                    VerticalAlignment = VerticalAlignment.Center
                });
            _pinSetBtn.VerticalAlignment = VerticalAlignment.Center;
            _pinBox.PasswordChanged += (_, _) => AdvancePinStep();
            var setLine = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                VerticalAlignment = VerticalAlignment.Center
            };
            setLine.Children.Add(_pinBox);
            setLine.Children.Add(_pinSetBtn);
            _pinSetGroup.Children.Add(Row("输入密码", _pinEntrySubtitle, setLine));

            _changeBtn.VerticalAlignment = VerticalAlignment.Center;
            _changeCancelBtn.VerticalAlignment = VerticalAlignment.Center;
            _changeBtn.Click += (_, _) => CommitChange();
            _changeCancelBtn.Click += (_, _) => ResetChange();
            _changeBox.PasswordChanged += (_, _) => AdvanceChange();
            var changeLine = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                VerticalAlignment = VerticalAlignment.Center
            };
            changeLine.Children.Add(_changeBox);
            changeLine.Children.Add(_changeBtn);
            changeLine.Children.Add(_changeCancelBtn);
            _pinManageGroup.Children.Add(Row("修改密码", _changeSubtitle, changeLine));

            _pinRemoveBtn.VerticalAlignment = VerticalAlignment.Center;
            _pinRemoveBox.PasswordChanged += (_, _) =>
            {
                _pinRemoveBtn.IsEnabled = _pinRemoveBox.Password.Length == 4;
            };
            var removeLine = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                VerticalAlignment = VerticalAlignment.Center
            };
            removeLine.Children.Add(_pinRemoveBox);
            removeLine.Children.Add(_pinRemoveBtn);
            _pinManageGroup.Children.Add(Row("移除密码", "当前密码", removeLine));

            _forgotBtn.VerticalAlignment = VerticalAlignment.Center;
            _forgotResetBtn.VerticalAlignment = VerticalAlignment.Center;
            _forgotCancelBtn.VerticalAlignment = VerticalAlignment.Center;
            _forgotBtn.Click += (_, _) => BeginForgot();
            _forgotResetBtn.Click += (_, _) => CommitForgot();
            _forgotCancelBtn.Click += (_, _) => ResetForgot();
            _forgotBox.PasswordChanged += (_, _) => AdvanceForgot();
            _forgotEntry.Children.Add(_forgotBox);
            _forgotEntry.Children.Add(_forgotResetBtn);
            _forgotEntry.Children.Add(_forgotCancelBtn);
            var forgotLine = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                VerticalAlignment = VerticalAlignment.Center
            };
            forgotLine.Children.Add(_forgotBtn);
            forgotLine.Children.Add(_forgotEntry);
            _pinManageGroup.Children.Add(Row("忘记密码", _forgotSubtitle, forgotLine));

            body.Children.Add(BlockTitle("隐私遮挡"));
            body.Children.Add(Card(new UIElement[]
            {
                autoLockRow,
                _pinSetGroup,
                _pinManageGroup,
                _pinHint
            }));

            // ── 密码遮挡 ────────────────────────────────────────────
            _pinSetBtn.Click += (_, _) => SetPin();
            _pinRemoveBtn.Click += (_, _) => RemovePin();
            RefreshPinSection();

            // 初值必须在所有控件都建好之后才同步 —— 否则会去碰还没赋值的字段
            UpdateSizeEnabled();
            SyncStyleControls();

            var scroller = new ScrollViewer
            {
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
                Content = body
            };

            // ── 底部「完成」：名称、文件夹、尺寸、外观在这里一次写回。密码不走这里。
            var doneBtn = new Button
            {
                Content = "完成",
                Width = 76,
                Height = 30,
                IsDefault = true,
                Cursor = Cursors.Hand,
                Style = Application.Current.Resources["FluentPrimaryBtnStyle"] as Style
            };
            doneBtn.Click += (_, _) => ApplyAndClose();

            var footer = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                HorizontalAlignment = HorizontalAlignment.Right,
                Margin = new Thickness(0, 14, 0, 6)
            };
            footer.Children.Add(doneBtn);

            // 三行 Grid：标题 Auto / 内容 * / 底部按钮 Auto。
            // 关键是把 scroller 放进 * 行 —— StackPanel 会给它无限高度，滚动条永远不出现。
            // 底边 18 + 底栏下边距 6 = 24，和全局设置「完成」栏离开窗口底的距离一致。
            var root = new Grid { Margin = new Thickness(20, 18, 20, 18) };
            root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
            root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            Grid.SetRow(header, 0);
            Grid.SetRow(scroller, 1);
            Grid.SetRow(footer, 2);
            root.Children.Add(header);
            root.Children.Add(scroller);
            root.Children.Add(footer);

            Content = new Border
            {
                Background = ThemeManager.Brush("PanelSolidBrush"),
                BorderBrush = ThemeManager.Brush("FieldBorderBrush"),
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(10),
                Child = root,
                Effect = new System.Windows.Media.Effects.DropShadowEffect
                {
                    BlurRadius = 18,
                    ShadowDepth = 4,
                    Direction = 270,
                    Color = Colors.Black,
                    Opacity = 0.45
                }
            };

            // 无系统标题栏 → 手动支持拖动
            MouseDown += (_, e) =>
            {
                if (e.ChangedButton == MouseButton.Left) DragMove();
            };
        }

        /// <summary>打开分区设置面板；点击「完成」且内容有变化时返回 true。</summary>
        public static bool Edit(PartitionModel model, Config config, Action onApplied)
        {
            var dlg = new PartitionSettingsDialog(model, config, onApplied);
            return dlg.ShowDialog() == true;
        }

    }
}
