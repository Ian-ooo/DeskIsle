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
        // MARK: - 标题栏外观（标题 / 图标 / 折叠 / 锁定压暗）

        /// <summary>
        /// 刷新标题栏的全部视觉状态。任何会影响标题栏的操作（锁定、置顶、折叠、
        /// 标题改名、屏幕锁定变化）之后都必须调它一次。
        /// </summary>
        public void RefreshChrome()
        {
            if (!Dispatcher.CheckAccess())
            {
                Dispatcher.Invoke(RefreshChrome);
                return;
            }
            // 分区被真正展开（点标题栏 / 设置面板取消折叠 / 导入配置）后，预览态必须作废：
            // 否则随后鼠标离开会走 EndHoverPeek，把「已展开」的窗口又收成 40 并藏掉内容。
            // 这里只清状态、不碰 HeightProperty —— ToggleCollapse 的展开动画可能正在跑。
            if (!Model.IsCollapsed && _isHoverPeeked)
            {
                _isHoverPeeked = false;
                _springLoadHeaderTimer?.Stop();
                _springLoadHeaderTimer = null;
            }
            UpdateHeaderUI();
            ApplyLockVisuals();
            ApplyPasscodeOverlay();
        }

        /// <summary>主题切换后由 App 调用：XAML 已自动换色，这里补刷代码算出的卡片底色与 DWM 材质。</summary>
        public void RefreshThemeColors()
        {
            if (!Dispatcher.CheckAccess()) { Dispatcher.Invoke(RefreshThemeColors); return; }
            ApplyCardBackground();
            RefreshChrome();
        }

        private void OnPasscodeChanged(string id)
        {
            if (!string.Equals(id, Model.Id, StringComparison.Ordinal)) return;
            if (!Dispatcher.CheckAccess()) { Dispatcher.Invoke(() => OnPasscodeChanged(id)); return; }
            ApplyPasscodeOverlay();
        }

        /// <summary>
        /// 密码遮挡：锁定态下虚化内容、盖住交互、辅助功能树隐藏，标题栏保持可拖动。
        /// ContentHost 的 BlurEffect 只在锁定时挂上 —— 解锁后必须移除，否则内容一直糊。
        /// </summary>
        private void ApplyPasscodeOverlay()
        {
            bool locked = PasscodeState.Instance.IsLocked(Model.Id, Model);
            // 头顶手掌按钮只在设了密码的分区出现。与位置锁独立 —— 位置锁定时仍可手动遮挡，
            // 因此不在这里按 IsLockedHere 压暗；可见性与高亮都随密码状态变化实时更新。
            // 高亮口径与锁定/置顶一致：遮挡中 = 琥珀色，已查看内容 = 普通色。
            PasscodeBtn.Visibility = PasscodeState.Instance.IsProtected(Model)
                ? Visibility.Visible : Visibility.Collapsed;
            PasscodeBtn.Foreground = locked ? AmberBrush : IdleBrush;
            PasscodeBtn.ToolTip = locked ? "内容已遮挡（点按保持遮挡）" : "手动遮挡内容";
            PasscodeOverlay.Visibility = locked ? Visibility.Visible : Visibility.Collapsed;
            ContentHost.Effect = locked ? new System.Windows.Media.Effects.BlurEffect { Radius = 12 } : null;
            ContentHost.IsHitTestVisible = !locked;
            // IsEnabled=false 会让 WPF 自动化树把内容标记为不可交互（读屏软件跳过），
            // 与 mac 端 `.accessibilityHidden` 等价——WPF 没有单独的隐藏附加属性。
            ContentHost.IsEnabled = !locked;
            if (locked)
            {
                PinBox.Text = "";
                PinMessage.Text = "";
                UnlockButton.IsEnabled = false;
                _pinRevealed = false;
                // TextChanged 只在值真的变化时才触发，清空本来就空的框不会触发。
                RefreshPinStars();
                PinBox.Focus();
            }
        }

        /// <summary>头顶手掌：手动遮挡内容。位置锁定不影响它 —— 两套机制独立。</summary>
        private void PasscodeBtn_Click(object sender, RoutedEventArgs e)
            => PasscodeState.Instance.Lock(Model.Id);

        private void PinBox_PreviewTextInput(object sender, TextCompositionEventArgs e)
        {
            // 只接受 ASCII 数字（与 PasscodeHash.IsValidPin 同口径，全角数字会被拒）；
            // 长度由 MaxLength=4 兜底。
            e.Handled = !e.Text.All(c => c >= '0' && c <= '9');
        }

        private void PinBox_KeyDown(object sender, KeyEventArgs e)
        {
            if (e.Key == Key.Enter) { SubmitPin(); e.Handled = true; }
        }

        /// <summary>眼睛打开时，已输入的那几位显示数字；关掉则全部是星号。</summary>
        private bool _pinRevealed;

        /// <summary>
        /// 框内四颗星：没输入是灰色，已输入的点亮。眼睛打开时点亮的那几位换成数字。
        /// </summary>
        private void RefreshPinStars()
        {
            string pin = PinBox.Text ?? "";
            var off = ThemeManager.Brush("GateDotOffBrush");
            var on = ThemeManager.Brush("GateDotOnBrush");
            for (int i = 0; i < PinStars.Children.Count; i++)
            {
                if (PinStars.Children[i] is not TextBlock star) continue;
                bool filled = i < pin.Length;
                // 眼睛闭上全是星号。睁开后已输入的显示数字，空位换成下划线。
                star.Text = !_pinRevealed ? "*" : (filled ? pin[i].ToString() : "_");
                star.Foreground = filled ? on : off;
                // 「*」下移 4px。下划线贴基线，上移 3px。数字不动。
                double dy = star.Text == "*" ? 4 : (star.Text == "_" ? -3 : 0);
                star.RenderTransform = new System.Windows.Media.TranslateTransform(0, dy);
            }
            // 图标表示当前状态：藏着是划掉的眼睛，明文是睁开的眼睛并加亮。
            var eyeBrush = _pinRevealed
                ? ThemeManager.Brush("FluentAccentBrush")
                : ThemeManager.Brush("GateSubtleTextBrush");
            PinEyeGlyph.Foreground = eyeBrush;
            PinEyeSlash.Stroke = eyeBrush;
            PinEyeSlash.Visibility = _pinRevealed ? Visibility.Collapsed : Visibility.Visible;
            PinEyeButton.ToolTip = _pinRevealed ? "隐藏密码" : "显示密码";
        }

        private void PinEye_Click(object sender, RoutedEventArgs e)
        {
            _pinRevealed = !_pinRevealed;
            RefreshPinStars();
            PinBox.Focus();
        }

        // 与 mac 的 canSubmit 同口径：满 4 位才点亮「查看内容」。
        // 锁定期内点按钮仍会走 Verify 返回 Locked 并给出倒计时提示，不会绕过限制。
        private void PinBox_TextChanged(object sender, TextChangedEventArgs e)
        {
            UnlockButton.IsEnabled = PinBox.Text.Length == 4;
            RefreshPinStars();
        }

        private void Unlock_Click(object sender, RoutedEventArgs e) => SubmitPin();

        private void SubmitPin()
        {
            var pin = PinBox.Text;
            if (pin.Length != 4) { PinMessage.Text = "请输入 4 位数字"; return; }
            int remaining;
            var result = PasscodeState.Instance.Verify(pin, Model.Id, Model, out remaining);
            switch (result)
            {
                case PasscodeState.VerifyResult.Ok:
                case PasscodeState.VerifyResult.NoPassword:
                    PinMessage.Text = ""; PinBox.Text = "";
                    break;
                case PasscodeState.VerifyResult.WrongPin:
                    PinMessage.Text = "密码不对，请重试"; PinBox.Text = "";
                    break;
                case PasscodeState.VerifyResult.Locked:
                    PinMessage.Text = $"输错太多，{remaining} 秒后再试"; PinBox.Text = "";
                    break;
            }
        }

        private void UpdateHeaderUI()
        {
            var (icon, text) = PartitionTitle.Split(Model.Title, Model.Type);
            IconText.Text = icon;
            TitleDisplay.Text = text;

            if (Model.Type == "invoice")
            {
                int total = Model.Invoices?.Count ?? 0;
                BadgeText.Text = total.ToString();
                BadgeText.Foreground = ThemeManager.Brush("TextSecondaryBrush");
                BadgeBorder.Background = ThemeManager.Brush("SubtleHoverFillBrush");
                BadgeBorder.Visibility = total > 0 ? Visibility.Visible : Visibility.Collapsed;
            }
            else if (Model.Type == "todo")
            {
                int total = Model.Todos.Count;
                if (total > 0)
                {
                    int done = Model.Todos.Count(t => t.Completed);
                    bool overdue = Model.Todos.Any(t => !t.Completed && TodoDue.IsOverdue(t.Due));
                    BadgeText.Text = $"{done}/{total}";
                    bool allDone = done == total;
                    if (overdue)
                    {
                        BadgeText.Foreground = ThemeManager.Brush("DangerBrush");
                        BadgeBorder.Background = ThemeManager.Brush("DangerSoftBrush");
                    }
                    else if (allDone)
                    {
                        BadgeText.Foreground = ThemeManager.Brush("SuccessBrush");
                        BadgeBorder.Background = ThemeManager.Brush("SuccessSoftBrush");
                    }
                    else
                    {
                        BadgeText.Foreground = ThemeManager.Brush("TextSecondaryBrush");
                        BadgeBorder.Background = ThemeManager.Brush("SubtleHoverFillBrush");
                    }
                    BadgeBorder.Visibility = Visibility.Visible;
                }
                else
                {
                    BadgeBorder.Visibility = Visibility.Collapsed;
                }
            }
            else
            {
                BadgeBorder.Visibility = Visibility.Collapsed;
            }

            // Fluent Chevron Glyph: &#xE70D; (ChevronDown) / &#xE70E; (ChevronUp)
            CollapseBtn.Content = Model.IsCollapsed ? "\uE70D" : "\uE70E";
            // ⚠️ 三段式口径：B+C 常驻挂载，**不**按 IsCollapsed / _isHoverPeeked 切 Visibility。
            // 旧实现在折叠瞬间卸载内容，窗口还要 280ms 才缩到 40，于是出现空灰窗口闪白；
            // hover peek 期间任何一次 RefreshChrome（主题切换 / 配置热重载）也会把刚展开的
            // 内容又藏回去，只剩一个被拉高的空窗口。
            // 现在露出多少只由 RevealWindow.Clip 决定，A 的 Padding 恒定不改（A 恒不动）。

            // 标题色 / 正文色：留空 = 跟随系统（不写死，深浅主题都能读）。
            var st = Model.Style;
            if (!string.IsNullOrWhiteSpace(st?.HeaderColor))
                TitleDisplay.Foreground = new SolidColorBrush(ParseHexColor(st!.HeaderColor, AccentColor));
            else
                TitleDisplay.ClearValue(TextBlock.ForegroundProperty);   // 回落到 XAML 的 DynamicResource

            ApplyCustomTextColor(st?.TextColor);
        }

        /// <summary>
        /// 应用分区级「正文色」。
        ///
        /// ⚠️ 只设 <c>TextElement.ForegroundProperty</c> 是**不够的**：内容视图
        /// （PortalView / NotesView / TodoView）里几乎每个 TextBlock / TextBox 都显式写了
        /// <c>Foreground="{DynamicResource TextPrimaryBrush}"</c>（以及 Secondary / Tertiary），
        /// 继承属性会被这些本地值挡掉 —— 表现就是「分区设置里改正文色完全没反应」。
        ///
        /// 修法：在 <c>ContentArea</c> 的局部资源字典里覆盖那三个键。DynamicResource 沿
        /// 逻辑树向上查找时先命中局部值，于是显式绑定也跟着换色；清空自定义色时把字典
        /// 清掉，主题切换仍能把文字带回系统色。局部字典只挂一次，之后靠 Clear / 重填切换，
        /// 避免每刷新一次就往 MergedDictionaries 里堆一层。
        /// </summary>
        private void ApplyCustomTextColor(string? hex)
        {
            if (!_textOverrideAttached)
            {
                ContentArea.Resources.MergedDictionaries.Add(_textOverride);
                _textOverrideAttached = true;
            }
            _textOverride.Clear();

            if (!string.IsNullOrWhiteSpace(hex))
            {
                var brush = new SolidColorBrush(
                    ParseHexColor(hex, ThemeManager.Color("TextPrimaryBrush")));
                foreach (var key in TextOverrideKeys) _textOverride[key] = brush;
                // 没显式设 Foreground 的文字仍走继承，这里一并给上。
                ContentArea.SetValue(TextElement.ForegroundProperty, brush);
            }
            else
            {
                ContentArea.ClearValue(TextElement.ForegroundProperty);  // 回落到主题前景色
            }
        }

        /// <summary>分区未自定义标题色时用的默认强调色（深色沿用 sky 青，浅色用 Win11 蓝）。</summary>
        private static Color AccentColor => ThemeManager.Color("HeaderAccentBrush");

        /// <summary>
        /// 锁定态下把「动不了」的按钮压暗并改写提示语。
        ///
        /// 「锁定」按钮自身**永不压暗** —— 它是锁定态下唯一还能操作的按钮，
        /// 压暗它等于把用户锁在外面，而这正是人们抱怨「锁定之后解不开」的根因。
        /// 「设置」也不压暗：面板里能看到锁定来源，是排查问题的入口。
        /// </summary>
        private void ApplyLockVisuals()
        {
            bool locked = Model.IsLocked;
            LockBtn.Content = locked ? "\uE72E" : "\uE785";
            LockBtn.Foreground = locked ? AmberBrush : IdleBrush;
            LockBtn.ToolTip = locked ? "解锁该分区" : "锁定分区位置与尺寸";

            double dim = IsLockedHere ? LockedOpacity : 1.0;
            PinBtn.Opacity = dim;
            CollapseBtn.Opacity = dim;
            DeleteBtn.Opacity = dim;

            // 置顶改的是窗口层级（可见行为的一部分），属于「改变分区自己」——
            // 锁定时一并压暗，判定在 Pin_Click 里与 mac / Electron 同源。
            PinBtn.Foreground = Model.IsAlwaysOnTop ? AccentBrush : IdleBrush;
            PinBtn.ToolTip = Model.IsAlwaysOnTop ? "取消置顶" : "置顶该分区";

            CollapseBtn.ToolTip = LockedTooltip(Model.IsCollapsed ? "展开分区" : "折叠分区", Model.IsCollapsed ? "展开" : "折叠");
            DeleteBtn.ToolTip = LockedTooltip("删除分区", "删除");
        }

        /// <summary>锁定态下把提示语换成「为什么点不动 + 该怎么解」。</summary>
        private string LockedTooltip(string normal, string action)
        {
            if (!IsLockedHere) return normal;
            if (Model.IsLocked && ScreenLocked) return $"已锁定（本屏 + 分区）：先解锁才能{action}";
            return Model.IsLocked
                ? $"分区已锁定：先解锁才能{action}"
                : $"本屏已锁定：先解锁本屏才能{action}";
        }

        /// <summary>
        /// 拦截因锁定而禁止的操作，并弹出**说清原因**的瞬时提示。
        /// 返回 true 表示「已被拦下，调用方应直接 return」。
        ///
        /// 提示分三种措辞是必要的：只说「已锁定」的话，分区锁的用户会去翻全局设置，
        /// 屏幕锁的用户会去翻分区标题栏 —— 两边都找不到解锁入口。
        /// </summary>
        private bool BlockedByLock(string action)
        {
            bool self = Model.IsLocked;
            bool screen = ScreenLocked;
            if (!self && !screen) return false;

            if (self && screen)
            {
                ToastWindow.ShowToast($"本屏与分区均已锁定，无法{action}",
                    "请先解锁本屏（导航栏或托盘菜单），再点标题栏的解锁按钮");
            }
            else if (self)
            {
                ToastWindow.ShowToast($"分区已锁定，无法{action}", "请先点标题栏最左侧的解锁按钮");
            }
            else
            {
                ToastWindow.ShowToast($"本屏已锁定，无法{action}", "请先在导航栏或托盘菜单解锁本屏");
            }
            return true;
        }

    }
}
