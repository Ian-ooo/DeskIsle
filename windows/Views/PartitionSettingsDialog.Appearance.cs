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
                Row("标题色", "", ColorStyleRow(_styleHeaderBox, PartitionLook.DefaultHeaderColor)),
                Row("正文色", "", ColorStyleRow(_styleTextColorBox, "#cccccc")),
                Row("背景色", "", ColorStyleRow(_styleBgBox, PartitionLook.DefaultBgColor))
            };

            // 把「浅色主题不生效」的常见原因写在面板里：分区级背景色一旦填了值就固定用
            // 这个色，深浅主题切换不会覆盖它；留空才是跟随全局。老配置里常残留深色底。
            items.Add(MakeHint("留空 = 跟随全局主题；填色后该分区固定用此色，切换深浅主题不会改变它。"));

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

        /// <summary>
        /// 与 mac <c>ColorStyleRow</c> 同构的取色行：9 色常用色板 + 当前色预览 + hex 输入框。
        ///
        /// ⚠️ 两个历史坑，改这里别退回去：
        /// ①以前只有「背景色」调了色板，标题色/正文色光秃秃一个输入框 —— 用户看到「外观里只展示了一行颜色」。
        ///   三行必须共用本方法。
        /// ②色板用横向 <see cref="StackPanel"/> 固定一行 9 个，不用 <see cref="WrapPanel"/>：
        ///   旧 WrapPanel 只给 132pt 宽，9×(14+4)=162pt 装不下，被挤成 7+2 两行还容易裁切。
        ///
        /// 颜色顺序来自 <see cref="PartitionLook.Palette"/>（三端同源）；空值代表「跟随全局」，
        /// 预览块此时用 fallback 色半透明示意，不画成实心黑误导用户。
        /// </summary>
        private static UIElement ColorStyleRow(TextBox box, string fallbackHex)
        {
            var wrap = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                VerticalAlignment = VerticalAlignment.Center
            };
            box.Width = AppearanceHexWidth;

            var palette = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                Margin = new Thickness(0, 0, 6, 0)
            };
            var preview = new Border
            {
                Width = AppearancePreviewWidth,
                Height = AppearancePreviewHeight,
                CornerRadius = new CornerRadius(4),
                BorderBrush = ThemeManager.Brush("FieldBorderBrush"),
                BorderThickness = new Thickness(1),
                Margin = new Thickness(0, 0, 6, 0)
            };

            void SyncPreview()
            {
                string? hex = NormalizeHexOrNull(box.Text);
                Color c = ParseHexColorCore(hex ?? fallbackHex);
                // 0x59 ≈ 35%：空值时是「示意色」，不是分区实际用的颜色。
                preview.Background = new SolidColorBrush(hex == null
                    ? Color.FromArgb(0x59, c.R, c.G, c.B)
                    : c);
            }

            foreach (var hex in PartitionLook.Palette)
            {
                var swatch = new Border
                {
                    Width = AppearanceSwatchSize,
                    Height = AppearanceSwatchSize,
                    CornerRadius = new CornerRadius(3),
                    Margin = new Thickness(0, 0, AppearanceSwatchGap, 0),
                    Cursor = Cursors.Hand,
                    Background = new SolidColorBrush(ParseHexColorCore(hex)),
                    BorderBrush = ThemeManager.Brush("FieldBorderBrush"),
                    BorderThickness = new Thickness(1),
                    ToolTip = hex
                };
                AutomationProperties.SetName(swatch, "色板 " + hex);
                swatch.MouseLeftButtonUp += (_, _) => box.Text = hex;
                palette.Children.Add(swatch);
            }

            // 手输 hex 或点色块都会走 TextChanged → 预览同步。
            box.TextChanged += (_, _) => SyncPreview();
            SyncPreview();

            wrap.Children.Add(palette);
            wrap.Children.Add(preview);
            wrap.Children.Add(box);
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

            if (_model.Type == "invoice" && !string.IsNullOrWhiteSpace(_invoiceFolder))
            {
                string oldFolder = _model.FolderPath ?? "";
                if (!string.Equals(System.IO.Path.GetFullPath(_invoiceFolder),
                        string.IsNullOrWhiteSpace(oldFolder) ? "" : System.IO.Path.GetFullPath(oldFolder),
                        StringComparison.OrdinalIgnoreCase))
                {
                    try
                    {
                        RelocateInvoiceFolder(oldFolder, _invoiceFolder);
                    }
                    catch (Exception ex)
                    {
                        MessageBox.Show("无法更换归档位置：" + ex.Message, "分区设置");
                        return;
                    }
                }
            }

            CommitStyle();

            _config.Save();
            _onApplied();
            DialogResult = true;
            Close();
        }

        private void RelocateInvoiceFolder(string oldFolder, string newFolder)
        {
            string dest = InvoiceStore.EnsureDirectory(newFolder);
            var names = (_model.Invoices ?? new List<InvoiceItem>())
                .Select(item => item.FileName ?? "")
                .Where(name => !string.IsNullOrWhiteSpace(name));
            var mapping = string.IsNullOrWhiteSpace(oldFolder)
                ? new Dictionary<string, string>()
                : InvoiceStore.RelocateFiles(oldFolder, dest, names);
            if (_model.Invoices != null)
            {
                foreach (var item in _model.Invoices)
                {
                    if (item.FileName != null && mapping.TryGetValue(item.FileName, out var stored))
                        item.FileName = stored;
                }
            }
            if (!string.IsNullOrWhiteSpace(oldFolder)
                && InvoiceStore.IsDefaultZoneDirectory(oldFolder, InvoiceStore.AppSupportDirectory())
                && !string.Equals(System.IO.Path.GetFullPath(oldFolder), System.IO.Path.GetFullPath(dest), StringComparison.OrdinalIgnoreCase)
                && System.IO.Directory.Exists(oldFolder))
            {
                try { System.IO.Directory.Delete(oldFolder, recursive: true); } catch { }
            }
            _model.FolderPath = dest;
        }

    }
}
