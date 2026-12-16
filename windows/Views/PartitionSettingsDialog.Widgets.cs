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
    public sealed partial class PartitionSettingsDialog : Window
    {
        // MARK: - 小部件工厂

        /// <summary>
        /// 面板表单框统一工厂。短值（宽高数字 / PIN / hex 色值）传 <see cref="HorizontalAlignment.Center"/>
        /// 居中，文本（分区名称）保持默认 Left —— 与 Windows 11 设置应用的口径一致：
        /// 定长的数值/代码居中更整齐，可变长文本靠左才符合阅读习惯。
        /// </summary>
        private static TextBox MakeTextBox(string text, double width,
            HorizontalAlignment halign = HorizontalAlignment.Left)
        {
            return new TextBox
            {
                Text = text,
                Width = width,
                Height = DeskField.Height,
                Background = ThemeManager.Brush("FieldBackgroundBrush"),
                Foreground = ThemeManager.Brush("TextPrimaryBrush"),
                BorderBrush = ThemeManager.Brush("FieldBorderBrush"),
                BorderThickness = new Thickness(1),
                FontSize = FieldFontSize,
                Padding = FieldPadding,
                HorizontalContentAlignment = halign,
                VerticalContentAlignment = VerticalAlignment.Center
            };
        }

        private static CheckBox MakeCheck(string label, bool isChecked)
        {
            return new CheckBox
            {
                Content = label,
                IsChecked = isChecked,
                Foreground = ThemeManager.Brush("TextPrimaryBrush"),
                FontSize = WinType.Body,
                Margin = new Thickness(0, 3, 0, 3)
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
                FontSize = WinType.Secondary,
                Foreground = ThemeManager.Brush("TextPrimaryBrush"),
                Background = ThemeManager.Brush("SubtleFillBrush"),
                BorderBrush = ThemeManager.Brush("FieldBorderBrush"),
                BorderThickness = new Thickness(1)
            };
            btn.Click += (_, _) => onClick();
            return btn;
        }

        /// <summary>
        /// 「减 / 数字输入 / 加」组合，整组宽度与外观块一致（AppearanceControlWidth）。
        /// 用 Grid 三列 Auto-*-Auto 而不是 StackPanel：数字框在中间列自动伸缩，
        /// ＋ 按钮必然贴住整组右缘 —— 与名称框 / 下拉框 / 色值框的右缘落在同一竖线上。
        /// 旧 StackPanel 里三个子项宽度是「拼」出来的，按钮宽度一旦变化（字体/缩放/DPI）
        /// 右缘就对不齐，这正是之前「宽高组的 ＋ 比别的控件左缩一截」的根因。
        /// </summary>
        private UIElement Stepper(TextBox box, Action onMinus, Action onPlus)
        {
            var grid = new Grid
            {
                Width = AppearanceControlWidth,
                VerticalAlignment = VerticalAlignment.Center
            };
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var minus = MakeGhostButton("−", onMinus);
            var plus = MakeGhostButton("+", onPlus);
            box.Margin = new Thickness(6, 0, 6, 0);
            box.HorizontalAlignment = HorizontalAlignment.Stretch;

            grid.Children.Add(minus);
            Grid.SetColumn(minus, 0);
            grid.Children.Add(box);
            Grid.SetColumn(box, 1);
            grid.Children.Add(plus);
            Grid.SetColumn(plus, 2);
            return grid;
        }

        /// <summary>
        /// 卡片内的说明 / 结果提示行统一口径（宽高、外观、隐私遮挡三处共用）。
        /// 之前三处各写各的：字号 11 与 WinType.Meta 混用、前景色 TextTertiary /
        /// TextSecondary / TextDisabled 三种、上边距 0/2/4 都有 —— 同一面板里深浅、
        /// 行距都不一致。统一用 TextSecondaryBrush：浅色主题下比 TextTertiaryBrush 可读，
        /// 又不像正文色那样抢视觉。
        /// </summary>
        private static TextBlock MakeHint(string text) => new()
        {
            Text = text,
            FontSize = WinType.Meta,
            TextWrapping = TextWrapping.Wrap,
            Margin = new Thickness(0, 4, 0, 0),
            Foreground = ThemeManager.Brush("TextSecondaryBrush")
        };

        private static TextBlock BlockTitle(string text) => new()
        {
            Text = text,
            FontSize = WinType.Secondary,
            FontWeight = FontWeights.SemiBold,
            Foreground = ThemeManager.Brush("TextTertiaryBrush"),
            Margin = new Thickness(4, 0, 0, 6)
        };

        private static Border Card(IEnumerable<UIElement> children)
        {
            var stack = new StackPanel();
            foreach (var child in children) stack.Children.Add(child);

            return new Border
            {
                Background = ThemeManager.Brush("PanelBackgroundBrush"),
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
                    FontSize = WinType.Body,
                    FontWeight = FontWeights.Medium,
                    Foreground = ThemeManager.Brush("TextPrimaryBrush")
                });
            }
            if (!string.IsNullOrEmpty(subtitle))
            {
                texts.Children.Add(new TextBlock
                {
                    Text = subtitle,
                    FontSize = WinType.Secondary,
                    Margin = new Thickness(0, 2, 0, 0),
                    TextWrapping = TextWrapping.Wrap,
                    Foreground = ThemeManager.Brush("TextTertiaryBrush")
                });
            }

            control.SetValue(Grid.ColumnProperty, 1);
            grid.Children.Add(texts);
            grid.Children.Add(control);
            return grid;
        }

        /// <summary>副标题是现成的 TextBlock，方便之后改成「新密码 / 确认密码」。</summary>
        private static UIElement Row(string title, TextBlock subtitle, UIElement control)
        {
            var grid = new Grid { Margin = new Thickness(0, 3, 0, 3) };
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var texts = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            texts.Children.Add(new TextBlock
            {
                Text = title,
                FontSize = WinType.Body,
                FontWeight = FontWeights.Medium,
                Foreground = ThemeManager.Brush("TextPrimaryBrush")
            });
            texts.Children.Add(subtitle);

            control.SetValue(Grid.ColumnProperty, 1);
            grid.Children.Add(texts);
            grid.Children.Add(control);
            return grid;
        }

        // ── 密码遮挡 ────────────────────────────────────────────────

        /// <summary>新密码输满 4 位后收起，同一行改成确认密码，设置按钮变为可点。</summary>
        private void AdvancePinStep()
        {
            if (_pinConfirming) return;
            string pin = _pinBox.Password;
            if (pin.Length != 4 || !PasscodeHash.IsValidPin(pin)) return;
            _pinFirst = pin;
            _pinConfirming = true;
            _pinBox.Password = "";
            RefreshPinSection();
        }

        /// <summary>回到「新密码」。清空时先挡住自动进入确认，避免把空串或确认内容当成新密码。</summary>
        private void ResetPinEntry()
        {
            _pinConfirming = true;
            _pinBox.Password = "";
            _pinFirst = "";
            _pinConfirming = false;
        }

        private void RefreshPinSection()
        {
            bool has = PasscodeState.Instance.IsProtected(_model);
            bool showSet = PasscodeSectionState.ShowSetRow(has);

            _pinSetGroup.Visibility = showSet ? Visibility.Visible : Visibility.Collapsed;
            _pinManageGroup.Visibility = PasscodeSectionState.ShowManageRows(has)
                ? Visibility.Visible : Visibility.Collapsed;
            _pinSetBtn.IsEnabled = _pinConfirming;
            _pinEntrySubtitle.Text = _pinConfirming ? "确认密码" : "新密码";

            _pinHint.Text = has
                ? "已设置密码遮挡。密码只存在本机，这里可以修改、移除，或确认本机身份后重设。"
                : "设 4 位数字后内容立即虚化，需输密码查看。仅防旁人窥屏，不是加密。";
        }

        private void SetPin()
        {
            if (!_pinConfirming)
            {
                _pinHint.Text = "请先输入新密码。";
                return;
            }
            var pin = _pinBox.Password;
            if (pin.Length != 4 || !PasscodeHash.IsValidPin(pin))
            {
                _pinHint.Text = "请输入 4 位数字";
                return;
            }
            if (pin != _pinFirst)
            {
                _pinHint.Text = "两次输入不一致";
                _pinBox.Password = "";
                return;
            }

            WritePin(pin);
            ResetPinEntry();
            RefreshPinSection();
        }

        private void WritePin(string pin)
        {
            var salt = new byte[PasscodeHash.SaltByteCount];
            System.Security.Cryptography.RandomNumberGenerator.Fill(salt);
            _model.PasscodeHash = PasscodeHash.Encode(pin, salt);
            _config.Save();
            PasscodeRecovery.Store(pin, _model.Id);
            PasscodeState.Instance.LockAfterSet(_model.Id);
        }

        /// <summary>当前密码输满就校验。通过后这一行改成新密码，再改成确认。</summary>
        private void AdvanceChange()
        {
            if (_changeBusy) return;
            string pin = _changeBox.Password;
            if (pin.Length != 4 || !PasscodeHash.IsValidPin(pin)) return;
            if (_changeStep == 0)
            {
                var result = PasscodeState.Instance.Verify(pin, _model.Id, _model, out int wait);
                _changeBusy = true;
                _changeBox.Password = "";
                _changeBusy = false;
                if (result != PasscodeState.VerifyResult.Ok)
                {
                    _pinHint.Text = result == PasscodeState.VerifyResult.Locked
                        ? $"输错太多，{wait} 秒后再试"
                        : "当前密码不对，请重试";
                    return;
                }
                _changeStep = 1;
                _changeSubtitle.Text = "新密码";
                _changeBtn.Content = "修改";
                _changeBtn.IsEnabled = false;
                _changeCancelBtn.Visibility = Visibility.Visible;
                _pinHint.Text = "";
                return;
            }
            if (_changeStep == 1)
            {
                _changeFirst = pin;
                _changeStep = 2;
                _changeSubtitle.Text = "确认密码";
                _changeBtn.Content = "确认修改";
                _changeBtn.IsEnabled = true;
                _changeBusy = true;
                _changeBox.Password = "";
                _changeBusy = false;
            }
        }

        private void ResetChange()
        {
            _changeBusy = true;
            _changeStep = 0;
            _changeFirst = "";
            _changeBox.Password = "";
            _changeBusy = false;
            _changeSubtitle.Text = "当前密码";
            _changeBtn.Content = "修改";
            _changeBtn.IsEnabled = false;
            _changeCancelBtn.Visibility = Visibility.Collapsed;
        }

        private void CommitChange()
        {
            if (_changeStep != 2) return;
            string pin = _changeBox.Password;
            if (pin.Length != 4 || !PasscodeHash.IsValidPin(pin))
            {
                _pinHint.Text = "请输入 4 位数字";
                return;
            }
            if (pin != _changeFirst)
            {
                _pinHint.Text = "两次输入不一致";
                _changeBusy = true;
                _changeBox.Password = "";
                _changeBusy = false;
                return;
            }
            WritePin(pin);
            ResetChange();
            _pinHint.Text = "密码已更新，内容已重新遮挡。";
        }

        private void BeginForgot()
        {
            string? pwd = TextPromptDialog.PromptPassword(
                "忘记密码",
                "输入当前 Windows 账户密码。确认后可以重设这个分区的密码。");
            if (pwd == null) return;
            if (!LocalIdentity.VerifyCurrentUser(pwd))
            {
                _pinHint.Text = "未能确认本机身份";
                return;
            }
            _forgotReady = true;
            _forgotBtn.Visibility = Visibility.Collapsed;
            _forgotEntry.Visibility = Visibility.Visible;
            _forgotSubtitle.Text = "新密码";
            _pinHint.Text = "";
        }

        private void AdvanceForgot()
        {
            if (!_forgotReady || _forgotBusy || _forgotStep != 0) return;
            string pin = _forgotBox.Password;
            if (pin.Length != 4 || !PasscodeHash.IsValidPin(pin)) return;
            _forgotFirst = pin;
            _forgotStep = 1;
            _forgotSubtitle.Text = "确认密码";
            _forgotResetBtn.IsEnabled = true;
            _forgotBusy = true;
            _forgotBox.Password = "";
            _forgotBusy = false;
        }

        private void ResetForgot()
        {
            _forgotBusy = true;
            _forgotReady = false;
            _forgotStep = 0;
            _forgotFirst = "";
            _forgotBox.Password = "";
            _forgotBusy = false;
            _forgotSubtitle.Text = "确认本机身份";
            _forgotResetBtn.IsEnabled = false;
            _forgotBtn.Visibility = Visibility.Visible;
            _forgotEntry.Visibility = Visibility.Collapsed;
        }

        private void CommitForgot()
        {
            if (_forgotStep != 1) return;
            string pin = _forgotBox.Password;
            if (pin.Length != 4 || !PasscodeHash.IsValidPin(pin))
            {
                _pinHint.Text = "请输入 4 位数字";
                return;
            }
            if (pin != _forgotFirst)
            {
                _pinHint.Text = "两次输入不一致";
                _forgotBusy = true;
                _forgotBox.Password = "";
                _forgotBusy = false;
                return;
            }
            WritePin(pin);
            ResetForgot();
            _pinHint.Text = "密码已重设，内容已重新遮挡。";
        }

        private void RemovePin()
        {
            // 移除必须校验当前 PIN：否则任何能打开设置面板的人都能直接抹掉遮挡。
            // 校验走 Verify（含失败计数 / 递增锁定），与 mac 端 verifyAndRemovePasscode 同口径。
            var pin = _pinRemoveBox.Password;
            if (pin.Length != 4 || !PasscodeHash.IsValidPin(pin))
            {
                _pinHint.Text = "请输入 4 位数字";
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
                ResetChange();
                ResetForgot();
                RefreshPinSection();
            }
            else if (result == PasscodeState.VerifyResult.Locked)
            {
                _pinHint.Text = $"输错太多，{remaining} 秒后再试";
                _pinRemoveBox.Password = "";
            }
            else
            {
                _pinHint.Text = "密码不对，请重试";
                _pinRemoveBox.Password = "";
            }
        }

    /// <summary>
    /// 分区设置里的 4 位密码框。空位是下划线，输入后换成数字。
    /// 对外仍用 <see cref="Password"/>，调用处不用改。
    /// </summary>
    private sealed class PinSlotField : Border
    {
        private readonly TextBox _box;
        private readonly TextBlock[] _slots = new TextBlock[4];

        public string Password
        {
            get => _box.Text ?? "";
            set => _box.Text = value ?? "";
        }

        public event EventHandler? PasswordChanged;

        public PinSlotField()
        {
            Width = 108;
            Height = DeskField.Height;
            CornerRadius = new CornerRadius(DeskField.CornerRadius);
            Background = ThemeManager.Brush("FieldBackgroundBrush");
            BorderBrush = ThemeManager.Brush("FieldBorderBrush");
            BorderThickness = new Thickness(1);

            _box = new TextBox
            {
                MaxLength = 4,
                Background = Brushes.Transparent,
                BorderThickness = new Thickness(0),
                Foreground = Brushes.Transparent,
                CaretBrush = Brushes.Transparent,
                SelectionBrush = Brushes.Transparent,
                SelectionTextBrush = Brushes.Transparent,
                HorizontalContentAlignment = HorizontalAlignment.Center,
                VerticalContentAlignment = VerticalAlignment.Center,
                FontSize = 16
            };
            _box.PreviewTextInput += (_, e) =>
            {
                e.Handled = e.Text.Any(c => c < '0' || c > '9');
            };
            DataObject.AddPastingHandler(_box, (_, e) =>
            {
                if (!e.DataObject.GetDataPresent(DataFormats.UnicodeText)) return;
                string text = e.DataObject.GetData(DataFormats.UnicodeText) as string ?? "";
                if (text.Any(c => c < '0' || c > '9')) e.CancelCommand();
            });
            _box.TextChanged += (_, _) =>
            {
                Refresh();
                PasswordChanged?.Invoke(this, EventArgs.Empty);
            };

            var slots = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
                IsHitTestVisible = false
            };
            var off = ThemeManager.Brush("GateDotOffBrush");
            for (int i = 0; i < 4; i++)
            {
                var slot = new TextBlock
                {
                    Text = "_",
                    Width = 14,
                    FontSize = 16,
                    FontWeight = FontWeights.Medium,
                    TextAlignment = TextAlignment.Center,
                    Margin = new Thickness(3, 0, 3, 0),
                    Foreground = off
                };
                _slots[i] = slot;
                slots.Children.Add(slot);
            }

            var grid = new Grid();
            grid.Children.Add(_box);
            grid.Children.Add(slots);
            Child = grid;
            Refresh();
        }

        private void Refresh()
        {
            string pin = Password;
            var on = ThemeManager.Brush("GateDotOnBrush");
            var off = ThemeManager.Brush("GateDotOffBrush");
            for (int i = 0; i < 4; i++)
            {
                bool filled = i < pin.Length;
                _slots[i].Text = filled ? pin[i].ToString() : "_";
                _slots[i].Foreground = filled ? on : off;
                _slots[i].RenderTransform = new TranslateTransform(0, filled ? 0 : -3);
            }
        }
    }
    }
}
