using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using DeskIsle.Services;

namespace DeskIsle.Views
{
    /// <summary>
    /// 一行文字的输入弹窗（命名布局预设用）。
    ///
    /// 为什么不用 WinForms 的 <c>Interaction.InputBox</c>：它需要额外引用
    /// <c>Microsoft.VisualBasic</c>，而本项目刻意保持**零第三方依赖**；
    /// 也为什么不用「自动按时间戳命名」省掉弹窗：布局预设的核心价值就是
    /// 「给这套摆法起个我记得住的名字」，省掉命名等于省掉这个功能的用途。
    ///
    /// 纯代码构建、不走 XAML，与其它新增面板保持同一风格。
    /// </summary>
    public sealed class TextPromptDialog : Window
    {
        private readonly TextBox _input;
        private string _result = string.Empty;

        private TextPromptDialog(string title, string prompt, string initial, string confirmLabel)
        {
            Title = title;
            WindowStyle = WindowStyle.None;
            AllowsTransparency = true;
            Background = Brushes.Transparent;
            ResizeMode = ResizeMode.NoResize;
            ShowInTaskbar = false;
            WindowStartupLocation = WindowStartupLocation.CenterScreen;
            Topmost = true;
            SizeToContent = SizeToContent.Height;
            Width = 360;
            FontFamily = (FontFamily)Application.Current.Resources["FluentFontFamily"];

            var head = new TextBlock
            {
                Text = title,
                FontSize = WinType.ModalTitle,
                FontWeight = FontWeights.SemiBold,
                Foreground = ThemeManager.Brush("TextPrimaryBrush")
            };
            var hint = new TextBlock
            {
                Text = prompt,
                FontSize = WinType.Secondary,
                Margin = new Thickness(0, 4, 0, 0),
                TextWrapping = TextWrapping.Wrap,
                Foreground = ThemeManager.Brush("TextTertiaryBrush")
            };

            _input = new TextBox
            {
                Text = initial,
                Height = DeskField.Height,
                Margin = new Thickness(0, 12, 0, 0),
                Background = ThemeManager.Brush("SubtleFillBrush"),
                Foreground = ThemeManager.Brush("TextPrimaryBrush"),
                BorderBrush = ThemeManager.Brush("FieldBorderBrush"),
                BorderThickness = new Thickness(1),
                FontSize = WinType.Field,
                Padding = new Thickness(DeskField.PaddingH, DeskField.PaddingV, DeskField.PaddingH, DeskField.PaddingV),
                VerticalContentAlignment = VerticalAlignment.Center,
                MaxLength = 24
            };
            _input.SelectAll();

            var cancelBtn = new Button
            {
                Content = "取消",
                Width = 72,
                Height = 28,
                Margin = new Thickness(0, 0, 8, 0),
                Cursor = Cursors.Hand,
                FontSize = WinType.Secondary,
                Foreground = ThemeManager.Brush("TextPrimaryBrush"),
                Background = ThemeManager.Brush("SubtleFillBrush"),
                BorderThickness = new Thickness(0)
            };
            cancelBtn.Click += (_, _) => { DialogResult = false; Close(); };

            var okBtn = new Button
            {
                Content = confirmLabel,
                Width = 72,
                Height = 28,
                IsDefault = true,
                Cursor = Cursors.Hand,
                Style = Application.Current.Resources["FluentPrimaryBtnStyle"] as Style
            };
            okBtn.Click += (_, _) => Accept();

            var footer = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                HorizontalAlignment = HorizontalAlignment.Right,
                Margin = new Thickness(0, 16, 0, 0)
            };
            footer.Children.Add(cancelBtn);
            footer.Children.Add(okBtn);

            var stack = new StackPanel { Margin = new Thickness(20, 18, 20, 18) };
            stack.Children.Add(head);
            stack.Children.Add(hint);
            stack.Children.Add(_input);
            stack.Children.Add(footer);

            Content = new Border
            {
                Background = ThemeManager.Brush("PanelSolidBrush"),
                BorderBrush = ThemeManager.Brush("FieldBorderBrush"),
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

            Loaded += (_, _) =>
            {
                _input.Focus();
                Keyboard.Focus(_input);
            };

            MouseDown += (_, e) =>
            {
                if (e.ChangedButton == MouseButton.Left) DragMove();
            };

            // 与其它无系统标题栏弹窗一致：Esc = 取消。
            PreviewKeyDown += (_, e) =>
            {
                if (e.Key != Key.Escape) return;
                e.Handled = true;
                DialogResult = false;
                Close();
            };
        }

        private void Accept()
        {
            string text = _input.Text.Trim();
            if (text.Length == 0) return;   // 空名字无从识别，直接不响应「确定」
            _result = text;
            DialogResult = true;
            Close();
        }

        /// <summary>
        /// 弹出输入框。用户点「确定」且输入非空时返回输入内容，否则返回 null。
        /// </summary>
        public static string? Prompt(string title, string prompt, string initial = "", string confirmLabel = "确定")
        {
            var dlg = new TextPromptDialog(title, prompt, initial, confirmLabel);
            MonitorService.CenterOnPrimary(dlg);
            return dlg.ShowDialog() == true ? dlg._result : null;
        }

        /// <summary>当前 Windows 账户密码。用 PasswordBox，不明文显示。</summary>
        public static string? PromptPassword(string title, string prompt, string confirmLabel = "确认身份")
        {
            var box = new PasswordBox
            {
                Height = DeskField.Height,
                Margin = new Thickness(0, 12, 0, 0),
                Background = ThemeManager.Brush("SubtleFillBrush"),
                Foreground = ThemeManager.Brush("TextPrimaryBrush"),
                BorderBrush = ThemeManager.Brush("FieldBorderBrush"),
                BorderThickness = new Thickness(1),
                FontSize = WinType.Field,
                Padding = new Thickness(DeskField.PaddingH, DeskField.PaddingV, DeskField.PaddingH, DeskField.PaddingV),
                MaxLength = 128
            };
            string? result = null;
            var dlg = new Window
            {
                Title = title,
                WindowStyle = WindowStyle.None,
                AllowsTransparency = true,
                Background = Brushes.Transparent,
                ResizeMode = ResizeMode.NoResize,
                ShowInTaskbar = false,
                WindowStartupLocation = WindowStartupLocation.CenterScreen,
                Topmost = true,
                SizeToContent = SizeToContent.Height,
                Width = 360,
                FontFamily = (FontFamily)Application.Current.Resources["FluentFontFamily"]
            };
            var cancelBtn = new Button
            {
                Content = "取消",
                Width = 72,
                Height = 28,
                Margin = new Thickness(0, 0, 8, 0),
                Cursor = Cursors.Hand,
                FontSize = WinType.Secondary,
                Foreground = ThemeManager.Brush("TextPrimaryBrush"),
                Background = ThemeManager.Brush("SubtleFillBrush"),
                BorderThickness = new Thickness(0)
            };
            cancelBtn.Click += (_, _) => { dlg.DialogResult = false; dlg.Close(); };
            var okBtn = new Button
            {
                Content = confirmLabel,
                Width = 88,
                Height = 28,
                IsDefault = true,
                Cursor = Cursors.Hand,
                Style = Application.Current.Resources["FluentPrimaryBtnStyle"] as Style
            };
            okBtn.Click += (_, _) =>
            {
                if (box.Password.Length == 0) return;
                result = box.Password;
                dlg.DialogResult = true;
                dlg.Close();
            };
            var footer = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                HorizontalAlignment = HorizontalAlignment.Right,
                Margin = new Thickness(0, 16, 0, 0)
            };
            footer.Children.Add(cancelBtn);
            footer.Children.Add(okBtn);
            var stack = new StackPanel { Margin = new Thickness(20, 18, 20, 18) };
            stack.Children.Add(new TextBlock
            {
                Text = title,
                FontSize = WinType.ModalTitle,
                FontWeight = FontWeights.SemiBold,
                Foreground = ThemeManager.Brush("TextPrimaryBrush")
            });
            stack.Children.Add(new TextBlock
            {
                Text = prompt,
                FontSize = WinType.Secondary,
                Margin = new Thickness(0, 4, 0, 0),
                TextWrapping = TextWrapping.Wrap,
                Foreground = ThemeManager.Brush("TextTertiaryBrush")
            });
            stack.Children.Add(box);
            stack.Children.Add(footer);
            dlg.Content = new Border
            {
                Background = ThemeManager.Brush("PanelSolidBrush"),
                BorderBrush = ThemeManager.Brush("FieldBorderBrush"),
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(10),
                Child = stack
            };
            dlg.Loaded += (_, _) => { box.Focus(); Keyboard.Focus(box); };
            dlg.PreviewKeyDown += (_, e) =>
            {
                if (e.Key != Key.Escape) return;
                e.Handled = true;
                dlg.DialogResult = false;
                dlg.Close();
            };
            MonitorService.CenterOnPrimary(dlg);
            return dlg.ShowDialog() == true ? result : null;
        }
    }
}
