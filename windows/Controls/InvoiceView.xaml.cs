using System;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using DeskIsle.Models;
using DeskIsle.Services;
using DeskIsle.Views;

namespace DeskIsle.Controls
{
    public partial class InvoiceView : UserControl
    {
        PartitionModel? _partition;
        Action? _onDataChanged;
        string _query = "";

        public InvoiceView()
        {
            InitializeComponent();
        }

        public int VisibleCount { get; private set; }

        public void BindData(PartitionModel partition, Action onDataChanged)
        {
            _partition = partition;
            _onDataChanged = onDataChanged;
            EnsureDirectory();
            Refresh();
        }

        void EnsureDirectory()
        {
            if (_partition == null) return;
            if (string.IsNullOrWhiteSpace(_partition.FolderPath) || !Directory.Exists(_partition.FolderPath))
            {
                _partition.FolderPath = InvoiceStore.CreateZoneDirectory(InvoiceStore.AppSupportDirectory(), _partition.Id);
                _onDataChanged?.Invoke();
            }
            _partition.Invoices ??= new System.Collections.Generic.List<InvoiceItem>();
            _partition.InvoiceFilter ??= "all";
            _partition.InvoiceSortBy ??= "date";
            _partition.InvoiceSortOrder ??= "desc";
        }

        public void Refresh()
        {
            if (_partition == null) return;
            var visible = InvoiceCatalog.Visible(_partition.Invoices, _partition.InvoiceFilter, _query,
                _partition.InvoiceSortBy, _partition.InvoiceSortOrder);
            VisibleCount = visible.Count;
            MonthTotalText.Text = InvoiceCatalog.FormatAmount(InvoiceCatalog.MonthlyUnreimbursedTotal(_partition.Invoices));
            if (string.IsNullOrEmpty(MonthTotalText.Text)) MonthTotalText.Text = "¥0.00";

            ListPanel.Children.Clear();
            EmptyText.Visibility = visible.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
            EmptyText.Text = (_partition.Invoices?.Count ?? 0) == 0 ? "导入图片或 PDF 发票" : "没有符合筛选的发票";
            foreach (var item in visible) ListPanel.Children.Add(BuildRow(item));
        }

        Border BuildRow(InvoiceItem item)
        {
            string dir = _partition?.FolderPath ?? "";
            string path = InvoiceStore.StoredPath(dir, item.FileName ?? "");
            var row = new Border
            {
                Padding = new Thickness(4, 6, 4, 6),
                Cursor = Cursors.Hand,
                Background = Brushes.Transparent
            };
            var grid = new Grid();
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(36) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var thumb = new Image { Width = 32, Height = 32, Stretch = Stretch.UniformToFill };
            TryLoadThumb(thumb, path);
            Grid.SetColumn(thumb, 0);

            var texts = new StackPanel { Margin = new Thickness(6, 0, 6, 0), VerticalAlignment = VerticalAlignment.Center };
            var titleRow = new StackPanel { Orientation = Orientation.Horizontal };
            titleRow.Children.Add(new TextBlock
            {
                Text = InvoiceCatalog.DisplayTitle(item.Title, item.FileName),
                FontSize = 12,
                FontWeight = FontWeights.Medium,
                TextTrimming = TextTrimming.CharacterEllipsis,
                MaxWidth = 140
            });
            if (item.Reimbursed)
            {
                titleRow.Children.Add(new TextBlock
                {
                    Text = "已报",
                    FontSize = 9,
                    Foreground = Brushes.SeaGreen,
                    Margin = new Thickness(4, 1, 0, 0)
                });
            }
            texts.Children.Add(titleRow);
            string date = InvoiceCatalog.DateLabel(item.Date);
            string kind = Path.GetExtension(item.FileName ?? "").TrimStart('.').ToUpperInvariant();
            texts.Children.Add(new TextBlock
            {
                Text = string.IsNullOrEmpty(date) ? kind : (string.IsNullOrEmpty(kind) ? date : date + " · " + kind),
                FontSize = 10,
                Foreground = Brushes.Gray
            });
            Grid.SetColumn(texts, 1);

            var amount = new TextBlock
            {
                Text = InvoiceCatalog.FormatAmount(item.Amount),
                FontWeight = FontWeights.SemiBold,
                FontSize = 12,
                VerticalAlignment = VerticalAlignment.Center,
                Margin = new Thickness(0, 0, 6, 0)
            };
            Grid.SetColumn(amount, 2);

            var copy = new Button { Content = "复制", Padding = new Thickness(6, 1, 6, 1), FontSize = 10 };
            copy.Click += (_, e) =>
            {
                e.Handled = true;
                CopyFile(item);
            };
            Grid.SetColumn(copy, 3);

            grid.Children.Add(thumb);
            grid.Children.Add(texts);
            grid.Children.Add(amount);
            grid.Children.Add(copy);
            row.Child = grid;
            row.MouseLeftButtonUp += (_, _) => OpenDetail(item);
            var menu = new ContextMenu();
            var open = new MenuItem { Header = "打开详情" };
            open.Click += (_, _) => OpenDetail(item);
            var copyItem = new MenuItem { Header = "复制文件" };
            copyItem.Click += (_, _) => CopyFile(item);
            menu.Items.Add(open);
            menu.Items.Add(copyItem);
            row.ContextMenu = menu;
            return row;
        }

        static void TryLoadThumb(Image image, string path)
        {
            try
            {
                if (!File.Exists(path)) return;
                string ext = Path.GetExtension(path).ToLowerInvariant();
                if (ext == ".pdf") return;
                var bmp = new BitmapImage();
                bmp.BeginInit();
                bmp.CacheOption = BitmapCacheOption.OnLoad;
                bmp.UriSource = new Uri(path);
                bmp.DecodePixelWidth = 64;
                bmp.EndInit();
                image.Source = bmp;
            }
            catch { }
        }

        void OpenDetail(InvoiceItem item)
        {
            if (_partition == null) return;
            var dlg = new InvoiceDetailWindow(_partition, item);
            dlg.Owner = Window.GetWindow(this);
            if (dlg.ShowDialog() == true)
            {
                _onDataChanged?.Invoke();
                Refresh();
            }
        }

        void CopyFile(InvoiceItem item)
        {
            if (_partition == null) return;
            string path = InvoiceStore.StoredPath(_partition.FolderPath ?? "", item.FileName ?? "");
            if (!File.Exists(path))
            {
                MessageBox.Show("找不到这张发票的文件", "复制发票");
                return;
            }
            SystemFileClipboard.WriteFiles(new[] { path });
        }

        void Import_Click(object sender, RoutedEventArgs e)
        {
            var dlg = new Microsoft.Win32.OpenFileDialog
            {
                Multiselect = true,
                Filter = "发票|*.pdf;*.png;*.jpg;*.jpeg;*.bmp;*.gif;*.tif;*.tiff;*.webp;*.heic|所有文件|*.*"
            };
            if (dlg.ShowDialog() == true) ImportPaths(dlg.FileNames);
        }

        public void ImportPaths(string[] paths)
        {
            if (_partition == null) return;
            EnsureDirectory();
            int imported = 0;
            var duplicates = new System.Collections.Generic.List<string>();
            foreach (string path in paths)
            {
                var outcome = InvoiceStore.ImportFile(path, _partition.FolderPath!, _partition.Invoices);
                if (outcome.Kind == InvoiceStore.ImportKind.Imported)
                {
                    var item = new InvoiceItem
                    {
                        FileName = outcome.FileName,
                        ContentHash = outcome.Hash,
                        Reimbursed = false
                    };
                    _partition.Invoices!.Add(item);
                    imported++;
                    string stored = InvoiceStore.StoredPath(_partition.FolderPath!, outcome.FileName);
                    _ = RecognizeLater(item, stored);
                }
                else if (outcome.Kind == InvoiceStore.ImportKind.Duplicate)
                {
                    duplicates.Add(Path.GetFileName(path));
                }
            }
            _onDataChanged?.Invoke();
            Refresh();
            if (duplicates.Count > 0)
            {
                MessageBox.Show("这张发票已经导入过：\n" + string.Join("\n", duplicates.Take(5)), "重复导入");
            }
            else if (imported == 0)
            {
                MessageBox.Show("没有可导入的发票，请选择图片或 PDF。", "导入发票");
            }
        }

        async Task RecognizeLater(InvoiceItem item, string stored)
        {
            try
            {
                await BackfillInvoiceNumbersAsync(item.Id);
                var draft = await InvoiceRecognizer.RecognizeAsync(stored);
                await Dispatcher.InvokeAsync(() =>
                {
                    if (_partition?.Invoices == null) return;
                    if (!string.IsNullOrWhiteSpace(draft.Number)
                        && InvoiceCatalog.DuplicateNumber(draft.Number, _partition.Invoices, item.Id) != null)
                    {
                        _partition.Invoices.Remove(item);
                        InvoiceStore.DeleteStoredFile(_partition.FolderPath ?? "", item.FileName ?? "",
                            InvoiceStore.AppSupportDirectory());
                        MessageBox.Show("这张发票已经导入过：" + (item.FileName ?? ""), "重复导入");
                        _onDataChanged?.Invoke();
                        Refresh();
                        return;
                    }
                    if (string.IsNullOrWhiteSpace(item.Title) && !string.IsNullOrWhiteSpace(draft.Title))
                        item.Title = draft.Title;
                    if (item.Amount == null && draft.Amount != null) item.Amount = draft.Amount;
                    if (string.IsNullOrWhiteSpace(item.Date) && !string.IsNullOrWhiteSpace(draft.Date))
                        item.Date = draft.Date;
                    if (string.IsNullOrWhiteSpace(item.InvoiceNumber) && !string.IsNullOrWhiteSpace(draft.Number))
                        item.InvoiceNumber = draft.Number;
                    if (!draft.IsEmpty) item.RecognitionDraft = true;
                    _onDataChanged?.Invoke();
                    Refresh();
                });
            }
            catch { }
        }

        async Task BackfillInvoiceNumbersAsync(string excludingId)
        {
            if (_partition?.Invoices == null) return;
            string directory = _partition.FolderPath ?? "";
            foreach (var other in _partition.Invoices.ToList())
            {
                if (string.Equals(other.Id, excludingId, StringComparison.Ordinal)) continue;
                if (!string.IsNullOrWhiteSpace(other.InvoiceNumber)) continue;
                string path = InvoiceStore.StoredPath(directory, other.FileName ?? "");
                var draft = await InvoiceRecognizer.RecognizeAsync(path);
                if (string.IsNullOrWhiteSpace(draft.Number)) continue;
                await Dispatcher.InvokeAsync(() =>
                {
                    if (string.IsNullOrWhiteSpace(other.InvoiceNumber))
                        other.InvoiceNumber = draft.Number;
                });
            }
        }

        void Search_TextChanged(object sender, TextChangedEventArgs e)
        {
            _query = SearchBox.Text ?? "";
            Refresh();
        }

        void Filter_Click(object sender, RoutedEventArgs e)
        {
            if (_partition == null || sender is not FrameworkElement fe || fe.Tag is not string tag) return;
            _partition.InvoiceFilter = tag;
            _onDataChanged?.Invoke();
            Refresh();
        }

        void SortDate_Click(object sender, RoutedEventArgs e) => ToggleSort("date");
        void SortAmount_Click(object sender, RoutedEventArgs e) => ToggleSort("amount");

        void ToggleSort(string key)
        {
            if (_partition == null) return;
            if (_partition.InvoiceSortBy == key)
                _partition.InvoiceSortOrder = _partition.InvoiceSortOrder == "asc" ? "desc" : "asc";
            else
            {
                _partition.InvoiceSortBy = key;
                _partition.InvoiceSortOrder = "desc";
            }
            _onDataChanged?.Invoke();
            Refresh();
        }

        void OnDragOver(object sender, DragEventArgs e)
        {
            e.Effects = e.Data.GetDataPresent(DataFormats.FileDrop) ? DragDropEffects.Copy : DragDropEffects.None;
            e.Handled = true;
        }

        void OnDrop(object sender, DragEventArgs e)
        {
            if (e.Data.GetData(DataFormats.FileDrop) is string[] paths) ImportPaths(paths);
            e.Handled = true;
        }
    }
}
