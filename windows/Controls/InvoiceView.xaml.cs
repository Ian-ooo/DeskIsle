using System;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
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
            if (string.IsNullOrWhiteSpace(_partition.FolderPath))
            {
                _partition.FolderPath = InvoiceStore.CreateZoneDirectory(InvoiceStore.AppSupportDirectory(), _partition.Id);
                _onDataChanged?.Invoke();
            }
            else if (!Directory.Exists(_partition.FolderPath))
            {
                Directory.CreateDirectory(_partition.FolderPath);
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
                _partition.InvoiceSortBy ?? "date", _partition.InvoiceSortOrder);
            VisibleCount = visible.Count;

            ListPanel.Children.Clear();
            EmptyPrompt.Visibility = visible.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
            bool searching = !string.IsNullOrWhiteSpace(_query);
            ClearSearchBtn.Visibility = string.IsNullOrEmpty(SearchBox.Text) ? Visibility.Collapsed : Visibility.Visible;
            if (visible.Count == 0 && searching)
            {
                EmptyIcon.Visibility = Visibility.Visible;
                EmptyText.Text = $"未找到与“{_query}”匹配的发票";
                EmptyClearSearchBtn.Visibility = Visibility.Visible;
            }
            else
            {
                EmptyIcon.Visibility = Visibility.Collapsed;
                EmptyClearSearchBtn.Visibility = Visibility.Collapsed;
                EmptyText.Text = (_partition.Invoices?.Count ?? 0) == 0 ? "拖入图片或 PDF 发票" : "没有符合筛选的发票";
            }
            ClearReimbursedBtn.Visibility = (_partition.Invoices?.Any(i => i.Reimbursed) ?? false)
                ? Visibility.Visible : Visibility.Collapsed;
            UpdateSortButtons();
            bool groupReimbursed = (_partition.InvoiceFilter ?? "all") == "all";
            if (groupReimbursed)
            {
                var unreimbursed = visible.Where(i => !i.Reimbursed).ToList();
                var reimbursed = visible.Where(i => i.Reimbursed).ToList();
                foreach (var item in unreimbursed) ListPanel.Children.Add(BuildRow(item));
                if (reimbursed.Count > 0)
                {
                    ListPanel.Children.Add(BuildReimbursedHeader(reimbursed.Count));
                    if (!_partition.IsReimbursedCollapsed)
                    {
                        foreach (var item in reimbursed) ListPanel.Children.Add(BuildRow(item));
                    }
                }
            }
            else
            {
                foreach (var item in visible) ListPanel.Children.Add(BuildRow(item));
            }
        }

        void UpdateSortButtons()
        {
            string by = _partition?.InvoiceSortBy ?? "date";
            string order = _partition?.InvoiceSortOrder ?? "desc";
            string arrow = order == "desc" ? " ↓" : " ↑";
            DateSortBtn.Content = by == "date" ? "日期" + arrow : "日期";
            AmountSortBtn.Content = by == "amount" ? "金额" + arrow : "金额";
            DateSortBtn.FontWeight = by == "date" ? FontWeights.SemiBold : FontWeights.Normal;
            AmountSortBtn.FontWeight = by == "amount" ? FontWeights.SemiBold : FontWeights.Normal;
        }

        static Grid MakeRowGrid()
        {
            var grid = new Grid();
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(PartitionMetrics.InvoiceDateColumnWidth) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(PartitionMetrics.InvoiceAmountColumnWidth) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(PartitionMetrics.InvoiceActionColumnWidth) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            return grid;
        }

        Border BuildReimbursedHeader(int count)
        {
            var header = new Border
            {
                Padding = new Thickness(4, 2, 4, 2),
                Height = PartitionMetrics.InvoiceReimbursedHeaderHeight,
                Cursor = Cursors.Hand,
                Background = Brushes.Transparent
            };
            var row = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            row.Children.Add(new TextBlock
            {
                Text = _partition?.IsReimbursedCollapsed == true ? "▸" : "▾",
                FontSize = 10,
                Width = 16,
                TextAlignment = TextAlignment.Center,
                Foreground = Brushes.Gray,
                Margin = new Thickness(0, 0, 6, 0),
                VerticalAlignment = VerticalAlignment.Center
            });
            row.Children.Add(new TextBlock
            {
                Text = "已报销 (" + count + ")",
                FontSize = 11,
                FontWeight = FontWeights.Medium,
                Foreground = Brushes.Gray,
                VerticalAlignment = VerticalAlignment.Center
            });
            header.Child = row;
            header.MouseLeftButtonUp += (_, e) =>
            {
                e.Handled = true;
                if (_partition == null) return;
                _partition.IsReimbursedCollapsed = !_partition.IsReimbursedCollapsed;
                _onDataChanged?.Invoke();
                Refresh();
            };
            return header;
        }

        Border BuildRow(InvoiceItem item)
        {
            var row = new Border
            {
                Padding = new Thickness(4, 2, 4, 2),
                Height = PartitionMetrics.InvoiceRowHeight,
                Cursor = Cursors.Hand,
                Background = Brushes.Transparent
            };
            var grid = MakeRowGrid();

            var mark = new Button
            {
                Content = item.Reimbursed ? "☑" : "☐",
                FontSize = 13,
                Width = 16,
                Padding = new Thickness(0),
                Margin = new Thickness(0, 0, 6, 0),
                HorizontalContentAlignment = HorizontalAlignment.Center,
                Background = Brushes.Transparent,
                BorderThickness = new Thickness(0),
                Foreground = item.Reimbursed ? Brushes.SeaGreen : Brushes.Gray,
                ToolTip = item.Reimbursed ? "取消报销" : "标记为已报销",
                Cursor = Cursors.Hand
            };
            mark.Click += (_, e) =>
            {
                e.Handled = true;
                SetReimbursed(item, !item.Reimbursed);
            };
            Grid.SetColumn(mark, 0);

            var title = new TextBlock
            {
                Text = InvoiceCatalog.DisplayTitle(item.Title, item.FileName),
                FontSize = 12,
                FontWeight = FontWeights.Medium,
                TextTrimming = TextTrimming.CharacterEllipsis,
                VerticalAlignment = VerticalAlignment.Center,
                TextDecorations = item.Reimbursed ? TextDecorations.Strikethrough : null
            };
            if (item.Reimbursed) title.Foreground = Brushes.Gray;
            Grid.SetColumn(title, 1);

            string date = InvoiceCatalog.DateLabel(item.Date);
            var dateText = new TextBlock
            {
                Text = date,
                FontSize = 10,
                Foreground = Brushes.Gray,
                VerticalAlignment = VerticalAlignment.Center,
                HorizontalAlignment = HorizontalAlignment.Right,
                TextAlignment = TextAlignment.Right,
                Width = PartitionMetrics.InvoiceDateColumnWidth,
                TextDecorations = item.Reimbursed ? TextDecorations.Strikethrough : null
            };
            Grid.SetColumn(dateText, 2);

            var amount = new TextBlock
            {
                Text = InvoiceCatalog.FormatAmount(item.Amount),
                FontWeight = FontWeights.SemiBold,
                FontSize = 12,
                VerticalAlignment = VerticalAlignment.Center,
                HorizontalAlignment = HorizontalAlignment.Right,
                TextAlignment = TextAlignment.Right,
                Width = PartitionMetrics.InvoiceAmountColumnWidth,
                TextDecorations = item.Reimbursed ? TextDecorations.Strikethrough : null
            };
            if (item.Reimbursed) amount.Foreground = Brushes.Gray;
            Grid.SetColumn(amount, 3);

            var copy = new Button
            {
                Content = new TextBlock
                {
                    Text = "\uE8C8",
                    FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets"),
                    FontSize = 10
                },
                Padding = new Thickness(4, 0, 4, 0),
                Background = Brushes.Transparent,
                BorderThickness = new Thickness(0),
                ToolTip = "复制这张发票文件",
                Cursor = Cursors.Hand
            };
            copy.Click += (_, e) =>
            {
                e.Handled = true;
                CopyFile(item);
            };
            Grid.SetColumn(copy, 4);

            var delete = new Button
            {
                Content = "×",
                FontSize = 12,
                Padding = new Thickness(4, 0, 4, 0),
                Background = Brushes.Transparent,
                BorderThickness = new Thickness(0),
                Visibility = Visibility.Collapsed,
                ToolTip = "删除这张发票",
                Cursor = Cursors.Hand
            };
            delete.Click += (_, e) =>
            {
                e.Handled = true;
                ConfirmDelete(item);
            };
            Grid.SetColumn(delete, 5);

            grid.Children.Add(mark);
            grid.Children.Add(title);
            grid.Children.Add(dateText);
            grid.Children.Add(amount);
            grid.Children.Add(copy);
            grid.Children.Add(delete);
            row.Child = grid;
            row.MouseLeftButtonUp += (_, e) =>
            {
                if (e.OriginalSource is DependencyObject src && FindParentButton(src) != null) return;
                OpenDetail(item);
            };
            row.MouseEnter += (_, _) => delete.Visibility = Visibility.Visible;
            row.MouseLeave += (_, _) => delete.Visibility = Visibility.Collapsed;
            return row;
        }

        static Button? FindParentButton(DependencyObject? node)
        {
            while (node != null)
            {
                if (node is Button button) return button;
                node = VisualTreeHelper.GetParent(node);
            }
            return null;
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

        void SetReimbursed(InvoiceItem item, bool reimbursed)
        {
            item.Reimbursed = reimbursed;
            _onDataChanged?.Invoke();
            Refresh();
        }

        void InvoiceContextMenu_Opening(object sender, ContextMenuEventArgs e)
        {
            if (_partition?.Invoices == null || !_partition.Invoices.Any(i => i.Reimbursed))
            {
                e.Handled = true;
            }
        }

        void ClearReimbursed_Click(object sender, RoutedEventArgs e)
        {
            if (_partition?.Invoices == null) return;
            var reimbursed = _partition.Invoices.Where(i => i.Reimbursed).ToList();
            if (reimbursed.Count == 0) return;
            var choice = MessageBox.Show("删除已报销发票？\n将移除 " + reimbursed.Count + " 张已报销发票，归档目录里的对应文件也会一起删掉。",
                "删除已报销发票", MessageBoxButton.OKCancel, MessageBoxImage.Question);
            if (choice != MessageBoxResult.OK) return;
            foreach (var item in reimbursed)
            {
                InvoiceStore.DeleteStoredFile(_partition.FolderPath ?? "", item.FileName ?? "", InvoiceStore.AppSupportDirectory());
                _partition.Invoices.Remove(item);
            }
            _onDataChanged?.Invoke();
            Refresh();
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

        void ConfirmDelete(InvoiceItem item)
        {
            if (_partition == null) return;
            string name = InvoiceCatalog.DisplayTitle(item.Title, item.FileName);
            var choice = MessageBox.Show("删除这张发票？\n「" + name + "」会从归档目录移除，列表里也不再显示。",
                "删除发票", MessageBoxButton.OKCancel, MessageBoxImage.Question);
            if (choice != MessageBoxResult.OK) return;
            InvoiceStore.DeleteStoredFile(_partition.FolderPath ?? "", item.FileName ?? "", InvoiceStore.AppSupportDirectory());
            _partition.Invoices?.Remove(item);
            _onDataChanged?.Invoke();
            Refresh();
        }

        public void ImportPaths(string[] paths)
        {
            if (_partition == null) return;
            EnsureDirectory();
            int imported = 0;
            var duplicates = new System.Collections.Generic.List<string>();
            foreach (string path in paths)
            {
                var outcome = InvoiceStore.ImportFile(path, _partition.FolderPath!, _partition.Invoices, InvoiceStore.AppSupportDirectory());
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

        void Search_KeyDown(object sender, KeyEventArgs e)
        {
            if (e.Key != Key.Escape) return;
            ClearSearch();
            e.Handled = true;
        }

        void ClearSearch_Click(object sender, RoutedEventArgs e) => ClearSearch();

        void ClearSearch()
        {
            if (string.IsNullOrEmpty(SearchBox.Text) && string.IsNullOrEmpty(_query)) return;
            SearchBox.Text = "";
            _query = "";
            Refresh();
        }

        void Filter_Click(object sender, RoutedEventArgs e)
        {
            if (_partition == null || sender is not FrameworkElement fe || fe.Tag is not string tag) return;
            _partition.InvoiceFilter = tag;
            _onDataChanged?.Invoke();
            Refresh();
        }

        void DateSort_Click(object sender, RoutedEventArgs e) => ToggleSort("date");

        void AmountSort_Click(object sender, RoutedEventArgs e) => ToggleSort("amount");

        void ToggleSort(string key)
        {
            if (_partition == null) return;
            if ((_partition.InvoiceSortBy ?? "date") == key)
            {
                _partition.InvoiceSortOrder = _partition.InvoiceSortOrder == "asc" ? "desc" : "asc";
            }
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
