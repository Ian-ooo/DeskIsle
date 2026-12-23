using System;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using DeskIsle.Controls;
using DeskIsle.Models;
using DeskIsle.Services;

namespace DeskIsle.Views
{
    public class InvoiceDetailWindow : Window
    {
        readonly PartitionModel _partition;
        readonly InvoiceItem _item;
        readonly TextBox _invoiceNumber = new();
        readonly TextBox _title = new();
        readonly TextBox _amount = new();
        readonly TextBox _date = new();
        readonly CheckBox _reimbursed = new() { Content = "已报销" };

        public InvoiceDetailWindow(PartitionModel partition, InvoiceItem item)
        {
            _partition = partition;
            _item = item;
            Title = "发票详情";
            Width = 680;
            Height = 500;
            WindowStartupLocation = WindowStartupLocation.CenterOwner;
            Background = Brushes.White;

            var root = new Grid { Margin = new Thickness(16) };
            root.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            root.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(260) });

            root.Children.Add(BuildPreview());
            var form = BuildForm();
            Grid.SetColumn(form, 1);
            root.Children.Add(form);
            Content = root;
        }

        UIElement BuildPreview()
        {
            string path = InvoiceStore.StoredPath(_partition.FolderPath ?? "", _item.FileName ?? "");
            var border = new Border { Margin = new Thickness(0, 0, 16, 0), Background = new SolidColorBrush(Color.FromRgb(245, 245, 247)) };
            try
            {
                string ext = Path.GetExtension(path).ToLowerInvariant();
                if (File.Exists(path) && ext != ".pdf")
                {
                    var bmp = new BitmapImage();
                    bmp.BeginInit();
                    bmp.CacheOption = BitmapCacheOption.OnLoad;
                    bmp.UriSource = new Uri(path);
                    bmp.EndInit();
                    border.Child = new Image { Source = bmp, Stretch = Stretch.Uniform };
                    return border;
                }
            }
            catch { }

            var panel = new StackPanel { VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
            panel.Children.Add(new TextBlock
            {
                Text = _item.FileName ?? "找不到原件",
                TextAlignment = TextAlignment.Center,
                Margin = new Thickness(8)
            });
            if (File.Exists(path))
            {
                var open = new Button { Content = "用系统程序打开原件", Padding = new Thickness(10, 4, 10, 4) };
                open.Click += (_, _) =>
                {
                    try
                    {
                        System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(path) { UseShellExecute = true });
                    }
                    catch { }
                };
                panel.Children.Add(open);
            }
            border.Child = panel;
            return border;
        }

        UIElement BuildForm()
        {
            var stack = new StackPanel();
            stack.Children.Add(new TextBlock { Text = "发票详情", FontSize = 16, FontWeight = FontWeights.SemiBold, Margin = new Thickness(0, 0, 0, 6) });
            stack.Children.Add(new TextBlock
            {
                Text = "识别结果是草稿，发票号码、抬头、金额和日期都可以改，对不上就手填。",
                FontSize = 11,
                Foreground = Brushes.Gray,
                TextWrapping = TextWrapping.Wrap,
                Margin = new Thickness(0, 0, 0, 10)
            });
            AddField(stack, "发票号码", _invoiceNumber, _item.InvoiceNumber ?? "");
            AddField(stack, "抬头", _title, _item.Title ?? "");
            AddField(stack, "金额", _amount, _item.Amount == null ? "" : _item.Amount.Value.ToString("0.00"));
            AddField(stack, "日期", _date, _item.Date ?? "");
            _reimbursed.IsChecked = _item.Reimbursed;
            _reimbursed.Margin = new Thickness(0, 8, 0, 8);
            stack.Children.Add(_reimbursed);
            if (_item.RecognitionDraft)
            {
                stack.Children.Add(new TextBlock { Text = "草稿", Foreground = Brushes.DarkOrange, FontSize = 11 });
            }
            stack.Children.Add(new TextBlock
            {
                Text = _item.FileName ?? "",
                FontSize = 10,
                Foreground = Brushes.Gray,
                Margin = new Thickness(0, 8, 0, 12)
            });

            var buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
            var delete = new Button { Content = "删除", Margin = new Thickness(0, 0, 8, 0), Padding = new Thickness(8, 3, 8, 3) };
            delete.Click += (_, _) =>
            {
                string name = InvoiceCatalog.DisplayTitle(_item.Title, _item.FileName);
                var choice = MessageBox.Show("删除这张发票？\n「" + name + "」会从归档目录移除，列表里也不再显示。",
                    "删除发票", MessageBoxButton.OKCancel, MessageBoxImage.Question);
                if (choice != MessageBoxResult.OK) return;
                InvoiceStore.DeleteStoredFile(_partition.FolderPath ?? "", _item.FileName ?? "", InvoiceStore.AppSupportDirectory());
                _partition.Invoices?.Remove(_item);
                DialogResult = true;
                Close();
            };
            var copy = new Button { Content = "复制文件", Margin = new Thickness(0, 0, 8, 0), Padding = new Thickness(8, 3, 8, 3) };
            copy.Click += (_, _) =>
            {
                string path = InvoiceStore.StoredPath(_partition.FolderPath ?? "", _item.FileName ?? "");
                if (File.Exists(path)) SystemFileClipboard.WriteFiles(new[] { path });
            };
            var cancel = new Button { Content = "取消", Margin = new Thickness(0, 0, 8, 0), Padding = new Thickness(8, 3, 8, 3) };
            cancel.Click += (_, _) => { DialogResult = false; Close(); };
            var save = new Button { Content = "保存", Padding = new Thickness(10, 3, 10, 3) };
            save.Click += (_, _) => Save();
            buttons.Children.Add(delete);
            buttons.Children.Add(copy);
            buttons.Children.Add(cancel);
            buttons.Children.Add(save);
            stack.Children.Add(buttons);
            return stack;
        }

        static void AddField(StackPanel stack, string label, TextBox box, string value)
        {
            stack.Children.Add(new TextBlock { Text = label, FontSize = 11, Foreground = Brushes.Gray });
            box.Text = value;
            box.Margin = new Thickness(0, 2, 0, 8);
            box.Padding = new Thickness(6, 4, 6, 4);
            stack.Children.Add(box);
        }

        void Save()
        {
            string number = InvoiceFields.NormalizeNumber(_invoiceNumber.Text);
            if (InvoiceCatalog.DuplicateNumber(number, _partition.Invoices, _item.Id) != null)
            {
                MessageBox.Show("这个发票号码已经存在", "发票详情");
                return;
            }
            _item.InvoiceNumber = number;
            _item.Title = (_title.Text ?? "").Trim();
            string amountText = (_amount.Text ?? "").Trim().Replace("¥", "").Replace("￥", "").Replace(",", "");
            _item.Amount = string.IsNullOrEmpty(amountText) ? null : InvoiceFields.ParseAmount(amountText);
            string dateText = (_date.Text ?? "").Trim();
            _item.Date = InvoiceFields.ParseDate(dateText) ?? dateText;
            _item.Reimbursed = _reimbursed.IsChecked == true;
            _item.RecognitionDraft = false;
            DialogResult = true;
            Close();
        }
    }
}
