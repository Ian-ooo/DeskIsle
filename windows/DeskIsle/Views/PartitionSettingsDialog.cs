using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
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
    /// 用纯代码构建、不走 XAML：面板元素全部可枚举，没有 x:Name 与代码后置的耦合，
    /// 新增一个文件也不会牵出 InitializeComponent / 分部类的一堆约定。
    /// </summary>
    public sealed class PartitionSettingsDialog : Window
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
        private readonly Button _autoFitBtn;
        private readonly TextBlock _sizeHint;
        private readonly string _icon;

        // ── 密码遮挡（4 位 PIN，隐私遮挡非加密） ─────────────────
        private readonly PasswordBox _pinBox = MakePinBox();
        private readonly PasswordBox _pinConfirmBox = MakePinBox();
        // 移除专用：必须先输入当前 PIN 校验，校验通过才删（防旁人打开设置面板直接抹掉遮挡）。
        private readonly PasswordBox _pinRemoveBox = MakePinBox();
        private readonly TextBlock _pinHint = new TextBlock { FontSize = 11, TextWrapping = TextWrapping.Wrap };
        private readonly Button _pinSetBtn = new Button { Content = "设置 / 修改", Width = 96, Margin = new Thickness(0, 0, 8, 0) };
        private readonly Button _pinRemoveBtn = new Button { Content = "校验并移除", Width = 96 };


        // 默认视图（仅「展示文件列表」的三种分区；与 mac 的 usesViewMode 同口径）
        private ComboBox? _viewModeBox;

        // ── 外观（分区级样式，覆盖全局） ──────────────────────────
        // ⚠️ 与 mac `PartitionSettingsView` / Electron `PartitionSettingsModal` **同一个六键契约**
        //    （bgColor / bgOpacity / borderRadius / blurAmount / headerColor / textColor），
        //    取值口径与夹取范围都在 `Services/PartitionLook.cs`，改那里三端一起变。
        private const double AppearanceControlWidth = 232;
        private const double AppearanceBgHexWidth = 92;
        private const double AppearancePaletteWidth = 132;

        // 表单输入框统一口径，与 mac 的 FieldStyle 一致（13pt / 内边距 8×5）。
        // 只作用于 MakeTextBox / PIN 框；便签、待办行内编辑、全局搜索另有紧凑字号体系。
        // 与 mac FieldStyle 同源：13pt / 8×5 / 高 30 / 圆角 6（圆角在 App.xaml 模板里取）。
        private const double FieldFontSize = DeskField.FontSize;
        private static readonly Thickness FieldPadding = new Thickness(
            DeskField.PaddingH, DeskField.PaddingV, DeskField.PaddingH, DeskField.PaddingV);

        private readonly TextBox _styleBgBox = MakeTextBox(string.Empty, AppearanceBgHexWidth);
        private readonly TextBox _styleHeaderBox = MakeTextBox(string.Empty, AppearanceControlWidth);
        private readonly TextBox _styleTextColorBox = MakeTextBox(string.Empty, AppearanceControlWidth);
        // 圆角值 / 模糊度 / 不透明度三个滑杆已移除（极少调整、易把分区调乱）：
        // 渲染层统一用固定默认值，背景不透明度只由全局滑杆控制。配置模型保留这三个字段
        // 仅供读老配置兼容，打开面板加载时清空，保存后死键自然消失。

        /// <summary>
        /// 哪些分区类型谈得上「视图」——与 mac 端 <c>usesViewMode</c> 严格同口径。
        /// 便签与待办是自由排版的容器，本来就没有网格 / 列表之分，给了就是个死开关。
        /// </summary>
        private static bool UsesViewMode(string type) =>
            type == "portal" || type == "collection";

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
            SizeToContent = SizeToContent.Height;
            Width = 400;
            MaxHeight = 720;
            FontFamily = (FontFamily)Application.Current.Resources["FluentFontFamily"];

            // ── 头部 ───────────────────────────────────────────────
            var headerIcon = new TextBlock
            {
                Text = "\uE713",   // Fluent Settings
                FontFamily = (FontFamily)Application.Current.Resources["FluentIconFont"],
                FontSize = AppType.ModalIcon,
                Foreground = new SolidColorBrush(Color.FromRgb(0x00, 0x78, 0xD4)),
                VerticalAlignment = VerticalAlignment.Center,
                Margin = new Thickness(0, 0, 8, 0)
            };
            var header = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                HorizontalAlignment = HorizontalAlignment.Center,
                Margin = new Thickness(0, 0, 0, 14)
            };
            header.Children.Add(headerIcon);
            header.Children.Add(new TextBlock
            {
                Text = "分区设置",
                FontSize = AppType.ModalTitle,
                FontWeight = FontWeights.SemiBold,
                Foreground = new SolidColorBrush(Color.FromRgb(0xF5, 0xF5, 0xF5)),
                VerticalAlignment = VerticalAlignment.Center
            });

            // ── 命名 ───────────────────────────────────────────────
            _titleBox = MakeTextBox(text, 160);
            _titleBox.MaxLength = MaxTitleChars;

            // ── 宽高设置 ───────────────────────────────────────────
            // 独立的「宽高设置」卡片：宽度 / 高度 / 自适应各占一行，复用与其他块相同的 Row。
            // 输入框加宽到 96 后，右侧控件整体宽度与外观块（AppearanceControlWidth）一致。
            _widthBox = MakeTextBox(((int)Math.Round(model.Width)).ToString(), 96);
            _heightBox = MakeTextBox(((int)Math.Round(model.Height)).ToString(), 96);
            _widthBox.LostFocus += (_, _) => CommitSize();
            _heightBox.LostFocus += (_, _) => CommitSize();

            var autoFitBtn = MakeGhostButton("按内容自适应高度", () =>
            {
                // 自适应由「拥有分区窗口」的一侧执行 —— 设置面板不该直接去改别人的 Height。
                // 执行完再把结果回填到输入框，否则用户会以为按钮没反应。
                AutoFitRequested?.Invoke();
                _heightBox.Text = ((int)Math.Round(_model.Height)).ToString();
            });
            _autoFitBtn = autoFitBtn;

            // ── 行为 ───────────────────────────────────────────────
            _lockedCheck = MakeCheck("锁定该分区（位置与尺寸）", model.IsLocked);
            _pinCheck = MakeCheck("置顶显示（浮于普通窗口之上）", model.IsAlwaysOnTop);
            _collapseCheck = MakeCheck("折叠该分区", model.IsCollapsed);

            // 尺寸随锁定状态启用 / 禁用：**锁定就该真的锁住尺寸**，
            // 否则从设置面板里还能改宽高，「已锁定」就成了一句空话。
            _lockedCheck.Checked += (_, _) => UpdateSizeEnabled();
            _lockedCheck.Unchecked += (_, _) => UpdateSizeEnabled();

            // ── 默认视图（仅展示文件列表的三种分区）─────────────────────────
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
            _sizeHint = new TextBlock
            {
                Text = "宽 × 高（像素）",
                FontSize = AppType.Meta,
                Margin = new Thickness(0, 2, 0, 0),
                TextWrapping = TextWrapping.Wrap,
                Foreground = new SolidColorBrush(Color.FromArgb(0x66, 0xFF, 0xFF, 0xFF))
            };

            var body = new StackPanel();
            body.Children.Add(BlockTitle("基本"));
            body.Children.Add(Card(new UIElement[] { Row("名称", "", _titleBox) }));

            body.Children.Add(BlockTitle("宽高设置"));
            body.Children.Add(Card(new UIElement[]
            {
                Row("宽度", "", Stepper(_widthBox, () => StepSize(0, -SizeStep), () => StepSize(0, SizeStep))),
                Row("高度", "", Stepper(_heightBox, () => StepSize(1, -SizeStep), () => StepSize(1, SizeStep))),
                Row("自适应", "", autoFitBtn),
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
                    FontSize = AppType.RowTitle,
                    Foreground = new SolidColorBrush(Colors.White),
                    VerticalAlignment = VerticalAlignment.Center
                });
            var pinButtons = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 4, 0, 4) };
            pinButtons.Children.Add(_pinSetBtn);
            pinButtons.Children.Add(_pinRemoveBtn);
            body.Children.Add(BlockTitle("隐私遮挡"));
            body.Children.Add(Card(new UIElement[]
            {
                autoLockRow,
                Row("PIN", "", _pinBox),
                Row("确认", "", _pinConfirmBox),
                Row("当前密码", "", _pinRemoveBox),
                pinButtons, _pinHint
            }));

            // ── 密码遮挡 ────────────────────────────────────────────
            _pinHint.Foreground = new SolidColorBrush(Color.FromRgb(0xA0, 0xA0, 0xA0));
            _pinSetBtn.Click += (_, _) => SetPin();
            _pinRemoveBtn.Click += (_, _) => RemovePin();
            RefreshPinHint();

            // 初值必须在所有控件都建好之后才同步 —— 否则会去碰还没赋值的字段
            UpdateSizeEnabled();
            SyncStyleControls();

            var scroller = new ScrollViewer
            {
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
                Content = body
            };

            // ── 底部按钮 ───────────────────────────────────────────
            var cancelBtn = MakeGhostButton("取消", Close);
            cancelBtn.Width = 76;
            cancelBtn.Height = 30;
            cancelBtn.Margin = new Thickness(0, 0, 8, 0);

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
                Margin = new Thickness(0, 14, 0, 0)
            };
            footer.Children.Add(cancelBtn);
            footer.Children.Add(doneBtn);

            var stack = new StackPanel { Margin = new Thickness(20, 18, 20, 18) };
            stack.Children.Add(header);
            stack.Children.Add(scroller);
            stack.Children.Add(footer);

            Content = new Border
            {
                Background = new SolidColorBrush(Color.FromArgb(0xF2, 0x1C, 0x1C, 0x22)),
                BorderBrush = new SolidColorBrush(Color.FromArgb(0x38, 0xFF, 0xFF, 0xFF)),
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(10),
                Child = stack,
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

        /// <summary>请求「按内容自适应高度」——由拥有分区窗口的一侧执行。</summary>
        public Action? AutoFitRequested { get; set; }

        /// <summary>打开分区设置面板；点击「完成」且内容有变化时返回 true。</summary>
        public static bool Edit(PartitionModel model, Config config, Action onApplied, Action? onAutoFit = null)
        {
            var dlg = new PartitionSettingsDialog(model, config, onApplied) { AutoFitRequested = onAutoFit };
            return dlg.ShowDialog() == true;
        }

        // MARK: - 尺寸步进

        /// <summary>
        /// 依据锁定状态启用 / 禁用尺寸控件，并把「为什么不能改」直接写在副标题上。
        ///
        /// 分两种锁定来源分别措辞 —— 只说「已锁定」的话，分区锁用户会去翻全局设置，
        /// 屏幕锁用户会去翻分区标题栏，两边都找不到（对应 mac 端同一处理）。
        /// </summary>
        private void UpdateSizeEnabled()
        {
            bool screenLocked = _config.IsScreenLocked(_model.ScreenId);
            bool partitionLocked = _lockedCheck.IsChecked == true;
            bool canEdit = !screenLocked && !partitionLocked;

            _widthBox.IsEnabled = canEdit;
            _heightBox.IsEnabled = canEdit;
            _autoFitBtn.IsEnabled = canEdit;

            _sizeHint.Text = canEdit
                ? "宽 × 高（像素）"
                : screenLocked
                    ? "本屏已锁定：请先在导航栏或托盘菜单解锁本屏"
                    : "分区已锁定：取消下方「行为」里的「锁定该分区」后即可调整尺寸";
        }

        private void StepSize(int axis, double delta)
        {
            CommitSize();   // 先落定用户手输的值，再基于它加减
            double current = axis == 0 ? _model.Width : _model.Height;
            double next = axis == 0
                ? Math.Max(MinPartitionWidth, current + delta)
                : Math.Max(MinPartitionHeight, current + delta);

            if (axis == 0)
            {
                _model.Width = next;
                _model.IsCustomWidth = true;   // 面板手改宽度 = 宽度固定
                _widthBox.Text = ((int)Math.Round(next)).ToString();
            }
            else
            {
                _model.Height = next;
                _heightBox.Text = ((int)Math.Round(next)).ToString();
            }
        }

        private void CommitSize()
        {
            if (double.TryParse(_widthBox.Text.Trim(), out double w))
            {
                double clamped = Math.Max(MinPartitionWidth, w);
                _model.Width = clamped;
                _model.IsCustomWidth = true;   // 面板手改宽度 = 宽度固定
                _widthBox.Text = ((int)Math.Round(clamped)).ToString();
            }
            else
            {
                _widthBox.Text = ((int)Math.Round(_model.Width)).ToString();
            }

            if (double.TryParse(_heightBox.Text.Trim(), out double h))
            {
                double clamped = Math.Max(MinPartitionHeight, h);
                _model.Height = clamped;
                _heightBox.Text = ((int)Math.Round(clamped)).ToString();
            }
            else
            {
                _heightBox.Text = ((int)Math.Round(_model.Height)).ToString();
            }
        }

        // MARK: - 外观（分区级样式）

        /// <summary>
        /// 把 <c>Model.Style</c> 的当前值灌进控件。
        /// ⚠️ 三个滑块的「未设置」初值各不相同：不透明度跟随<b>全局</b>设置、圆角与模糊跟随
        /// <see cref="PartitionLook"/> 的默认值 —— 这样老分区打开面板看到的就是它现在的样子。
        /// </summary>
        private void SyncStyleControls()
        {
            var st = _model.Style;
            _styleBgBox.Text = st?.BgColor ?? string.Empty;
            _styleHeaderBox.Text = st?.HeaderColor ?? string.Empty;
            _styleTextColorBox.Text = st?.TextColor ?? string.Empty;

            // 读老配置时清掉这三个死键：渲染层已忽略它们，保存后不再写回。
            if (st != null)
            {
                st.BgOpacity = null;
                st.BorderRadius = null;
                st.BlurAmount = null;
            }
        }

        /// <summary>外观卡片。返回空列表表示这个分区类型不适用（目前所有类型都适用）。</summary>
        private List<UIElement> BuildAppearanceBlock()
        {
            var items = new List<UIElement>
            {
                Row("标题色", "", _styleHeaderBox),
                Row("正文色", "", _styleTextColorBox),
                Row("背景色", "", HexWithPalette(_styleBgBox, _styleBgBox))
            };

            var reset = MakeGhostButton("恢复默认（跟随全局）", () =>
            {
                _styleBgBox.Text = string.Empty;
                _styleHeaderBox.Text = string.Empty;
                _styleTextColorBox.Text = string.Empty;
            });
            reset.HorizontalAlignment = HorizontalAlignment.Left;
            reset.Margin = new Thickness(0, 6, 0, 0);
            items.Add(reset);
            return items;
        }

        /// <summary>色值输入框 + 一排常用色快捷按钮（色板与 mac / Electron 同序）。</summary>
        private UIElement HexWithPalette(TextBox box, TextBox _)
        {
            var wrap = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            wrap.Children.Add(box);

            var palette = new WrapPanel { Width = AppearancePaletteWidth, Margin = new Thickness(8, 0, 0, 0) };
            foreach (var hex in PartitionLook.Palette)
            {
                var swatch = new Border
                {
                    Width = 14,
                    Height = 14,
                    CornerRadius = new CornerRadius(3),
                    Margin = new Thickness(0, 0, 4, 4),
                    Cursor = Cursors.Hand,
                    Background = new SolidColorBrush(ParseHexColorCore(hex)),
                    BorderBrush = new SolidColorBrush(Color.FromArgb(0x40, 0xFF, 0xFF, 0xFF)),
                    BorderThickness = new Thickness(1),
                    ToolTip = hex
                };
                swatch.MouseLeftButtonUp += (_, _) => box.Text = hex;
                palette.Children.Add(swatch);
            }
            wrap.Children.Add(palette);
            return wrap;
        }

        /// <summary>
        /// 归一 hex 输入：非法或空 → null（= 跟随全局 / 跟随系统）。
        /// <b>不抛异常</b>：用户手输的可能是「#fff」「红色」之类，静默回落比弹窗好。
        /// </summary>
        private static string? NormalizeHexOrNull(string? raw)
        {
            var s = (raw ?? string.Empty).Trim();
            if (s.Length == 0) return null;
            if (!s.StartsWith("#")) s = "#" + s;
            var body = s.Substring(1);
            if (body.Length != 3 && body.Length != 6 && body.Length != 8) return null;
            foreach (var c in body)
            {
                if (!Uri.IsHexDigit(c)) return null;
            }
            if (body.Length == 3)
            {
                s = "#" + body[0] + body[0] + body[1] + body[1] + body[2] + body[2];
            }
            return s.ToLowerInvariant();
        }

        private static Color ParseHexColorCore(string hex)
        {
            try { return (Color)ColorConverter.ConvertFromString(hex); }
            catch { return Colors.Gray; }
        }

        /// <summary>
        /// 回写外观。⚠️ <b>等于默认值的项一律写 null</b>，而不是写死数字：
        /// 写死之后将来调默认观感时，这些老分区会被自己当年落盘的值钉住升不了级。
        /// </summary>
        private void CommitStyle()
        {
            var st = _model.EditableStyle;
            st.BgColor = NormalizeHexOrNull(_styleBgBox.Text);
            st.HeaderColor = NormalizeHexOrNull(_styleHeaderBox.Text);
            st.TextColor = NormalizeHexOrNull(_styleTextColorBox.Text);
            // 圆角 / 模糊 / 不透明度不再写入（UI 已移除，渲染统一固定默认值）。
            // 三个字段保持 null：老配置里的死值已在 SyncStyleControls 清空。

            // 一个键都没写 → 整个 style 不落盘（保持「完全跟随全局」）。
            if (st.IsEmpty) _model.Style = null;
        }

        private void ApplyAndClose()
        {
            CommitSize();

            string newText = _titleBox.Text.Trim();
            if (newText.Length > MaxTitleChars) newText = newText.Substring(0, MaxTitleChars);
            if (newText.Length == 0) newText = Services.PartitionTitle.Split(_model.Title, _model.Type).Text;
            _model.Title = Services.PartitionTitle.Compose(_icon, newText);

            _model.IsLocked = _lockedCheck.IsChecked == true;
            _model.IsAlwaysOnTop = _pinCheck.IsChecked == true;
            _model.IsCollapsed = _collapseCheck.IsChecked == true;

            // 只有建过这个控件才回写：其余类型的分区不该因为打开一次设置面板
            // 就被迫得到一个 ViewMode（便签/待办本来就用不上）。
            if (_viewModeBox != null)
            {
                _model.ViewMode = _viewModeBox.SelectedValue as string == "list" ? "list" : "grid";
            }

            CommitStyle();

            _config.Save();
            _onApplied();
            DialogResult = true;
            Close();
        }

        // MARK: - 小部件工厂

        /// <summary>PIN 框与其它表单输入框同一口径（13pt / 8×5 / 30 高）。</summary>
        private static PasswordBox MakePinBox() => new PasswordBox
        {
            MaxLength = 4,
            Width = 90,
            Height = DeskField.Height,
            PasswordChar = '•',
            FontSize = FieldFontSize,
            Padding = FieldPadding,
            VerticalContentAlignment = VerticalAlignment.Center
        };

        private static TextBox MakeTextBox(string text, double width)
        {
            return new TextBox
            {
                Text = text,
                Width = width,
                Height = DeskField.Height,
                Background = new SolidColorBrush(Color.FromArgb(0x15, 0xFF, 0xFF, 0xFF)),
                Foreground = new SolidColorBrush(Colors.White),
                BorderBrush = new SolidColorBrush(Color.FromArgb(0x30, 0xFF, 0xFF, 0xFF)),
                BorderThickness = new Thickness(1),
                FontSize = FieldFontSize,
                Padding = FieldPadding,
                VerticalContentAlignment = VerticalAlignment.Center
            };
        }

        private static CheckBox MakeCheck(string label, bool isChecked)
        {
            return new CheckBox
            {
                Content = label,
                IsChecked = isChecked,
                Foreground = new SolidColorBrush(Color.FromRgb(0xF5, 0xF5, 0xF5)),
                FontSize = AppType.RowTitle,
                Margin = new Thickness(0, 4, 0, 4)
            };
        }

        private Button MakeGhostButton(string label, Action onClick)
        {
            var btn = new Button
            {
                Content = label,
                Height = 26,
                Padding = new Thickness(10, 0, 10, 0),
                MinWidth = 48,
                Cursor = Cursors.Hand,
                FontSize = AppType.Hint,
                Foreground = new SolidColorBrush(Color.FromRgb(0xF5, 0xF5, 0xF5)),
                Background = new SolidColorBrush(Color.FromArgb(0x1A, 0xFF, 0xFF, 0xFF)),
                BorderBrush = new SolidColorBrush(Color.FromArgb(0x30, 0xFF, 0xFF, 0xFF)),
                BorderThickness = new Thickness(1)
            };
            btn.Click += (_, _) => onClick();
            return btn;
        }

        /// <summary>「减/加 + 数字输入」组合，宽度与外观块控件一致，标题交给 Row。</summary>
        private UIElement Stepper(TextBox box, Action onMinus, Action onPlus)
        {
            var wrap = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                VerticalAlignment = VerticalAlignment.Center,
                Width = AppearanceControlWidth
            };
            wrap.Children.Add(MakeGhostButton("−", onMinus));
            box.Margin = new Thickness(6, 0, 6, 0);
            wrap.Children.Add(box);
            wrap.Children.Add(MakeGhostButton("+", onPlus));
            return wrap;
        }

        private static TextBlock BlockTitle(string text) => new()
        {
            Text = text,
            FontSize = AppType.Hint,
            FontWeight = FontWeights.SemiBold,
            Foreground = new SolidColorBrush(Color.FromArgb(0x99, 0xFF, 0xFF, 0xFF)),
            Margin = new Thickness(4, 0, 0, 6)
        };

        private static Border Card(IEnumerable<UIElement> children)
        {
            var stack = new StackPanel();
            foreach (var child in children) stack.Children.Add(child);

            return new Border
            {
                Background = new SolidColorBrush(Color.FromArgb(0x0C, 0xFF, 0xFF, 0xFF)),
                CornerRadius = new CornerRadius(8),
                Padding = new Thickness(14, 12, 14, 12),
                Margin = new Thickness(0, 0, 0, 14),
                Child = stack
            };
        }

        private static UIElement Row(string title, string subtitle, UIElement control)
        {
            var grid = new Grid { Margin = new Thickness(0, 3, 0, 3) };
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var texts = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            if (!string.IsNullOrEmpty(title))
            {
                texts.Children.Add(new TextBlock
                {
                    Text = title,
                    FontSize = AppType.RowTitle,
                    FontWeight = FontWeights.Medium,
                    Foreground = new SolidColorBrush(Colors.White)
                });
            }
            if (!string.IsNullOrEmpty(subtitle))
            {
                texts.Children.Add(new TextBlock
                {
                    Text = subtitle,
                    FontSize = AppType.Hint,
                    Margin = new Thickness(0, 2, 0, 0),
                    TextWrapping = TextWrapping.Wrap,
                    Foreground = new SolidColorBrush(Color.FromArgb(0x66, 0xFF, 0xFF, 0xFF))
                });
            }

            control.SetValue(Grid.ColumnProperty, 1);
            grid.Children.Add(texts);
            grid.Children.Add(control);
            return grid;
        }

        // ── 密码遮挡 ────────────────────────────────────────────────

        private void RefreshPinHint()
        {
            bool has = PasscodeState.Instance.IsProtected(_model);
            _pinHint.Text = has
                ? "已设置密码遮挡。密码只存在本机凭据区，配置里只有不可逆哈希。"
                : "设 4 位数字后内容立即虚化，需输密码查看。仅防旁人窥屏，不是加密；忘记可在分区内确认本机身份后重设。";
        }

        private void SetPin()
        {
            var pin = _pinBox.Password;
            if (pin.Length != 4 || !PasscodeHash.IsValidPin(pin))
            {
                _pinHint.Text = "请输入 4 位数字。";
                return;
            }
            if (pin != _pinConfirmBox.Password)
            {
                _pinHint.Text = "两次输入不一致。";
                return;
            }
            var salt = new byte[PasscodeHash.SaltByteCount];
            System.Security.Cryptography.RandomNumberGenerator.Fill(salt);
            _model.PasscodeHash = PasscodeHash.Encode(pin, salt);
            _config.Save();
            PasscodeRecovery.Store(pin, _model.Id);
            PasscodeState.Instance.LockAfterSet(_model.Id);
            _pinBox.Password = "";
            _pinConfirmBox.Password = "";
            RefreshPinHint();
        }

        private void RemovePin()
        {
            // 移除必须校验当前 PIN：否则任何能打开设置面板的人都能直接抹掉遮挡。
            // 校验走 Verify（含失败计数 / 递增锁定），与 mac 端 verifyAndRemovePasscode 同口径。
            var pin = _pinRemoveBox.Password;
            if (pin.Length != 4 || !PasscodeHash.IsValidPin(pin))
            {
                _pinHint.Text = "请输入当前 4 位密码。";
                return;
            }
            var result = PasscodeState.Instance.Verify(pin, _model.Id, _model, out int remaining);
            if (result == PasscodeState.VerifyResult.Ok)
            {
                _model.PasscodeHash = null;
                _config.Save();
                PasscodeRecovery.Remove(_model.Id);
                PasscodeState.Instance.Forget(_model.Id);
                _pinRemoveBox.Password = "";
                RefreshPinHint();
            }
            else if (result == PasscodeState.VerifyResult.Locked)
            {
                _pinHint.Text = $"输错太多，{remaining} 秒后再试。";
                _pinRemoveBox.Password = "";
            }
            else
            {
                _pinHint.Text = "密码不对，请重试。";
                _pinRemoveBox.Password = "";
            }
        }
    }
}
