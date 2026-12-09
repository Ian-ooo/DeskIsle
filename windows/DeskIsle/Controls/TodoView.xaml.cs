using System;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using DeskIsle.Models;
using DeskIsle.Services;
using DeskIsle.Views;

namespace DeskIsle.Controls
{
    public partial class TodoView : UserControl
    {
        private PartitionModel? _partition;
        private Action? _onDataChanged;

        public TodoView()
        {
            InitializeComponent();
        }

        private bool _isCompletedCollapsed = true;

        public void BindData(PartitionModel partition, Action onDataChanged)
        {
            _partition = partition;
            _onDataChanged = onDataChanged;
            _filterMode = _partition.TodoFilterMode ?? "all";
            _isCompletedCollapsed = _partition.IsCompletedCollapsed;
            UpdateView();
        }

        private string _filterMode = "all";

        private void FilterBtn_Click(object sender, RoutedEventArgs e)
        {
            if (sender is FrameworkElement fe && fe.Tag is string tag)
            {
                _filterMode = tag;
                if (_partition != null)
                {
                    _partition.TodoFilterMode = tag;
                    _onDataChanged?.Invoke();
                }
                UpdateView();
            }
        }

        private void UpdateView()
        {
            if (_partition == null) return;
            var uncompleted = _partition.Todos.Where(t => !t.Completed);
            var completed = _partition.Todos.Where(t => t.Completed);

            if (_filterMode == "active" || _filterMode == "today")
            {
                completed = Enumerable.Empty<TodoItem>();
            }
            else if (_filterMode == "high")
            {
                uncompleted = uncompleted.Where(t => t.Priority == "high");
                completed = completed.Where(t => t.Priority == "high");
            }
            if (_filterMode == "today")
            {
                uncompleted = uncompleted.Where(t => TodoDue.IsAttention(t.Due));
            }

            FilterAllBtn.IsChecked = _filterMode == "all";
            FilterActiveBtn.IsChecked = _filterMode == "active";
            FilterHighBtn.IsChecked = _filterMode == "high";
            FilterTodayBtn.IsChecked = _filterMode == "today";

            var uncompletedList = uncompleted.ToList();
            var completedList = completed.ToList();

            TodoItemsControl.ItemsSource = uncompletedList;
            CompletedItemsControl.ItemsSource = completedList;

            bool isEmpty = uncompletedList.Count == 0 && completedList.Count == 0;
            EmptyStatePanel.Visibility = isEmpty ? Visibility.Visible : Visibility.Collapsed;
            TodoScrollViewer.Visibility = isEmpty ? Visibility.Collapsed : Visibility.Visible;

            bool hasCompleted = completedList.Count > 0;
            ClearCompletedBtn.Visibility = _partition.Todos.Any(t => t.Completed) ? Visibility.Visible : Visibility.Collapsed;
            CompletedSectionHeader.Visibility = hasCompleted ? Visibility.Visible : Visibility.Collapsed;
            CompletedTitle.Text = $"已完成 ({completedList.Count})";
            UpdateCompletedVisibility();

            TodoItemsControl.Items.Refresh();
            CompletedItemsControl.Items.Refresh();
        }

        private void CompletedHeader_Click(object sender, MouseButtonEventArgs e)
        {
            _isCompletedCollapsed = !_isCompletedCollapsed;
            if (_partition != null)
            {
                _partition.IsCompletedCollapsed = _isCompletedCollapsed;
                _onDataChanged?.Invoke();
            }
            UpdateCompletedVisibility();
        }

        private void UpdateCompletedVisibility()
        {
            CompletedChevron.Text = _isCompletedCollapsed ? "\uE76C" : "\uE70D";
            CompletedItemsControl.Visibility = _isCompletedCollapsed ? Visibility.Collapsed : Visibility.Visible;
        }

        private void InputBox_KeyDown(object sender, KeyEventArgs e)
        {
            if (e.Key == Key.Enter)
            {
                string text = InputBox.Text.Trim();
                if (!string.IsNullOrEmpty(text) && _partition != null)
                {
                    _partition.Todos.Add(new TodoItem
                    {
                        Id = Guid.NewGuid().ToString(),
                        Text = text,
                        Completed = false,
                        Priority = "medium"
                    });
                    InputBox.Text = string.Empty;
                    UpdateView();
                    _onDataChanged?.Invoke();
                }
            }
        }

        private void CheckBox_Click(object sender, RoutedEventArgs e)
        {
            UpdateView();
            _onDataChanged?.Invoke();
        }

        private void Priority_Click(object sender, RoutedEventArgs e)
        {
            if (sender is FrameworkElement elem && elem.DataContext is TodoItem item)
            {
                CyclePriority(item);
            }
        }

        private void CyclePriority(TodoItem item)
        {
            item.Priority = item.Priority switch
            {
                "high" => "medium",
                "medium" => "low",
                _ => "high"
            };
            UpdateView();
            _onDataChanged?.Invoke();
        }

        private void DeleteTodo_Click(object sender, RoutedEventArgs e)
        {
            if (sender is FrameworkElement elem && elem.DataContext is TodoItem item && _partition != null)
            {
                _partition.Todos.Remove(item);
                UpdateView();
                _onDataChanged?.Invoke();
            }
        }

        private void ClearCompleted_Click(object sender, RoutedEventArgs e)
        {
            if (_partition != null)
            {
                _partition.Todos.RemoveAll(t => t.Completed);
                UpdateView();
                _onDataChanged?.Invoke();
            }
        }

        private void DisplayText_MouseLeftButtonUp(object sender, MouseButtonEventArgs e)
        {
            if (_todoDragMoved || sender is not TextBlock tb || tb.Parent is not Grid grid) return;
            int index = CaretIndexAt(tb.Text ?? string.Empty, e.GetPosition(tb).X, tb);
            StartInlineEdit(tb, grid, index);
            e.Handled = true;
        }

        /// <summary>点在文字右边的空白（这一行的尾部）时，光标直接放到末尾。</summary>
        private void TodoTextColumn_MouseLeftButtonUp(object sender, MouseButtonEventArgs e)
        {
            if (_todoDragMoved || e.ClickCount != 1 || sender is not Grid grid) return;
            var tb = grid.Children.OfType<TextBlock>().FirstOrDefault(t => t.Name == "DisplayText");
            if (tb == null || tb.Visibility != Visibility.Visible) return;
            double textWidth = tb.ActualWidth;
            if (textWidth > 0 && e.GetPosition(grid).X <= textWidth + 2) return;
            StartInlineEdit(tb, grid, (tb.Text ?? string.Empty).Length);
            e.Handled = true;
        }

        private void StartInlineEdit(TextBlock tb, Grid grid, int caretIndex)
        {
            if (grid.Children.OfType<TextBox>().FirstOrDefault() is TextBox editBox && tb.DataContext is TodoItem item)
            {
                // 该行已在编辑中（右键菜单再点「编辑待办」）＝ mac 端的「完成编辑」：
                // 先提交，避免下面 editBox.Text = item.Text 把未提交的输入重置掉。
                if (editBox.Visibility == Visibility.Visible)
                {
                    CommitInlineEdit(editBox, grid, item);
                    return;
                }
                tb.Visibility = Visibility.Collapsed;
                editBox.Visibility = Visibility.Visible;
                editBox.Text = item.Text;
                int index = Math.Clamp(caretIndex, 0, editBox.Text.Length);
                if (Window.GetWindow(editBox) is PartitionWindow partition)
                    partition.ActivateAsNormalWindow();
                editBox.Focus();
                Keyboard.Focus(editBox);
                ApplyPendingCaret(editBox, index, 0);
            }
        }

        /// <summary>
        /// 把插入点留在点击处并开始闪。窗口还没激活、或聚焦后又把整段选中时，再压几拍。
        /// </summary>
        private static void ApplyPendingCaret(TextBox editBox, int index, int attempt)
        {
            if (attempt >= 8 || editBox.Visibility != Visibility.Visible) return;
            var window = Window.GetWindow(editBox);
            bool ready = window?.IsActive == true && editBox.IsKeyboardFocused;
            if (ready)
                PlaceCaret(editBox, index);
            if (!ready || attempt < 3)
            {
                editBox.Dispatcher.BeginInvoke(
                    new Action(() => ApplyPendingCaret(editBox, index, attempt + 1)),
                    DispatcherPriority.Input);
            }
        }

        private static void PlaceCaret(TextBox editBox, int index)
        {
            int at = Math.Clamp(index, 0, editBox.Text.Length);
            editBox.SelectionStart = at;
            editBox.SelectionLength = 0;
        }

        /// <summary>点击落在第几个字上。点在字的右半边时，插入点算在这个字后面。</summary>
        private static int CaretIndexAt(string text, double x, TextBlock tb)
        {
            if (string.IsNullOrEmpty(text) || x <= 0) return 0;
            double dpi = VisualTreeHelper.GetDpi(tb).PixelsPerDip;
            var typeface = new Typeface(tb.FontFamily, tb.FontStyle, tb.FontWeight, tb.FontStretch);
            double prev = 0;
            for (int i = 1; i <= text.Length; i++)
            {
                var formatted = new FormattedText(
                    text.Substring(0, i),
                    CultureInfo.CurrentUICulture,
                    FlowDirection.LeftToRight,
                    typeface,
                    tb.FontSize,
                    Brushes.Black,
                    dpi);
                double width = formatted.WidthIncludingTrailingWhitespace;
                if (x <= width)
                    return x - prev > (width - prev) / 2 ? i : i - 1;
                prev = width;
            }
            return text.Length;
        }

        private void EditBox_KeyDown(object sender, KeyEventArgs e)
        {
            if (sender is TextBox editBox && editBox.Parent is Grid grid && editBox.DataContext is TodoItem item)
            {
                if (e.Key == Key.Enter)
                {
                    CommitInlineEdit(editBox, grid, item);
                    e.Handled = true;
                }
                else if (e.Key == Key.Escape)
                {
                    CancelInlineEdit(editBox, grid);
                    e.Handled = true;
                }
            }
        }

        private void EditBox_LostFocus(object sender, RoutedEventArgs e)
        {
            if (sender is TextBox editBox && editBox.Parent is Grid grid && editBox.DataContext is TodoItem item)
            {
                CommitInlineEdit(editBox, grid, item);
            }
        }

        /// <summary>
        /// 提交当前正在进行的行内编辑（两个列表都找）。
        /// 对应 mac 端 TodoRow.onDisappear 的兜底提交：行容器即将销毁/重建时调用。
        /// </summary>
        private void CommitActiveEdit()
        {
            foreach (var itemsControl in new ItemsControl[] { TodoItemsControl, CompletedItemsControl })
            {
                var editBox = FindVisualChild<TextBox>(itemsControl, "EditBox");
                if (editBox != null && editBox.Visibility == Visibility.Visible &&
                    editBox.DataContext is TodoItem item && editBox.Parent is Grid grid)
                {
                    CommitInlineEdit(editBox, grid, item);
                }
            }
        }

        private void CommitInlineEdit(TextBox editBox, Grid grid, TodoItem item)
        {
            if (editBox.Visibility != Visibility.Visible) return;
            string newText = editBox.Text.Trim();
            if (!string.IsNullOrEmpty(newText) && newText != item.Text)
            {
                item.Text = newText;
                _onDataChanged?.Invoke();
            }
            editBox.Visibility = Visibility.Collapsed;
            if (grid.Children.OfType<TextBlock>().FirstOrDefault() is TextBlock tb)
            {
                tb.Visibility = Visibility.Visible;
            }
            // TodoItem 没实现 INPC，UI 靠 Items.Refresh 刷新；已完成列表的行
            // 也可能被编辑，两个列表都要刷，否则已完成行编辑后显示旧文字。
            TodoItemsControl.Items.Refresh();
            CompletedItemsControl.Items.Refresh();
        }

        private void CancelInlineEdit(TextBox editBox, Grid grid)
        {
            editBox.Visibility = Visibility.Collapsed;
            if (grid.Children.OfType<TextBlock>().FirstOrDefault() is TextBlock tb)
            {
                tb.Visibility = Visibility.Visible;
            }
        }

        private void ContextMenuToggle_Click(object sender, RoutedEventArgs e)
        {
            if (sender is MenuItem mi && mi.DataContext is TodoItem item)
            {
                item.Completed = !item.Completed;
                UpdateView();
                _onDataChanged?.Invoke();
            }
        }

        private void ContextMenuPriority_Click(object sender, RoutedEventArgs e)
        {
            if (sender is MenuItem mi && mi.DataContext is TodoItem item)
            {
                CyclePriority(item);
            }
        }

        private void ContextMenuSetHighPriority_Click(object sender, RoutedEventArgs e) => SetPriority(sender, "high");
        private void ContextMenuSetMediumPriority_Click(object sender, RoutedEventArgs e) => SetPriority(sender, "medium");
        private void ContextMenuSetLowPriority_Click(object sender, RoutedEventArgs e) => SetPriority(sender, "low");

        private void ContextMenuDueToday_Click(object sender, RoutedEventArgs e) => SetDue(sender, DateTime.Today);

        private void ContextMenuDueTomorrow_Click(object sender, RoutedEventArgs e)
            => SetDue(sender, DateTime.Today.AddDays(1));

        private void ContextMenuClearDue_Click(object sender, RoutedEventArgs e)
        {
            if (TodoFromMenu(sender) is TodoItem item) ApplyDue(item, null);
        }

        private void ContextMenuPickDue_Click(object sender, RoutedEventArgs e)
        {
            if (TodoFromMenu(sender) is TodoItem item) PickDue(item);
        }

        private void DueLabel_Click(object sender, RoutedEventArgs e)
        {
            if (sender is FrameworkElement fe && fe.DataContext is TodoItem item) PickDue(item);
        }

        private static TodoItem? TodoFromMenu(object sender)
            => sender is MenuItem mi ? mi.DataContext as TodoItem : null;

        private void SetDue(object sender, DateTime date)
        {
            if (TodoFromMenu(sender) is TodoItem item) ApplyDue(item, TodoDue.Store(date));
        }

        private void ApplyDue(TodoItem item, string? due)
        {
            item.Due = string.IsNullOrEmpty(due) ? null : due;
            UpdateView();
            _onDataChanged?.Invoke();
        }

        private void PickDue(TodoItem item)
        {
            var picker = new DatePicker
            {
                SelectedDate = TodoDue.TryParse(item.Due, out var existing) ? existing : DateTime.Today
            };
            var ok = new Button { Content = "确定", Width = 72, Margin = new Thickness(0, 8, 0, 0), IsDefault = true };
            var panel = new StackPanel { Margin = new Thickness(12) };
            panel.Children.Add(picker);
            panel.Children.Add(ok);
            var owner = Window.GetWindow(this);
            var win = new Window
            {
                Title = "到期日",
                Content = panel,
                SizeToContent = SizeToContent.WidthAndHeight,
                WindowStartupLocation = owner != null
                    ? WindowStartupLocation.CenterOwner
                    : WindowStartupLocation.CenterScreen,
                ResizeMode = ResizeMode.NoResize,
                Owner = owner
            };
            ok.Click += (_, _) => win.DialogResult = true;
            if (win.ShowDialog() == true && picker.SelectedDate is DateTime chosen)
            {
                ApplyDue(item, TodoDue.Store(chosen));
            }
        }

        private void SetPriority(object sender, string priority)
        {
            if (sender is MenuItem mi && mi.DataContext is TodoItem item)
            {
                item.Priority = priority;
                UpdateView();
                _onDataChanged?.Invoke();
            }
        }

        private void ContextMenuEdit_Click(object sender, RoutedEventArgs e)
        {
            if (sender is MenuItem mi && mi.DataContext is TodoItem item)
            {
                // 两个列表都要查：已完成区的行只存在于 CompletedItemsControl，
                // 原先只查 TodoItemsControl 会让已完成行的右键编辑静默失效。
                foreach (var itemsControl in new ItemsControl[] { TodoItemsControl, CompletedItemsControl })
                {
                    var container = itemsControl.ItemContainerGenerator.ContainerFromItem(item) as FrameworkElement;
                    if (container == null) continue;
                    var textBlock = FindVisualChild<TextBlock>(container, "DisplayText");
                    var grid = textBlock?.Parent as Grid;
                    if (textBlock != null && grid != null)
                    {
                        StartInlineEdit(textBlock, grid, (item.Text ?? string.Empty).Length);
                        return;
                    }
                }
            }
        }

        private static T? FindVisualChild<T>(DependencyObject parent, string name) where T : FrameworkElement
        {
            int count = VisualTreeHelper.GetChildrenCount(parent);
            for (int i = 0; i < count; i++)
            {
                var child = VisualTreeHelper.GetChild(parent, i);
                if (child is T element && element.Name == name) return element;
                var found = FindVisualChild<T>(child, name);
                if (found != null) return found;
            }
            return null;
        }

        private Point _dragStartPoint;
        private bool _todoDragMoved;

        private void ItemBorder_PreviewMouseLeftButtonDown(object sender, MouseButtonEventArgs e)
        {
            _todoDragMoved = false;
            // 如果点在复选框、文本编辑框、删除按钮上，不触发拖拽
            if (e.OriginalSource is DependencyObject dep)
            {
                if (FindVisualParent<CheckBox>(dep) != null ||
                    FindVisualParent<TextBox>(dep) != null ||
                    FindVisualParent<Button>(dep) != null)
                {
                    return;
                }
            }
            _dragStartPoint = e.GetPosition(null);
        }

        private void ItemBorder_PreviewMouseMove(object sender, MouseEventArgs e)
        {
            if (e.LeftButton == MouseButtonState.Pressed && sender is Border border && border.DataContext is TodoItem item)
            {
                Point pos = e.GetPosition(null);
                Vector diff = _dragStartPoint - pos;
                if (Math.Abs(diff.X) > SystemParameters.MinimumHorizontalDragDistance ||
                    Math.Abs(diff.Y) > SystemParameters.MinimumVerticalDragDistance)
                {
                    _todoDragMoved = true;
                    var data = new DataObject("TodoItem", item.Id);
                    DragDrop.DoDragDrop(border, data, DragDropEffects.Move);
                }
            }
        }

        private void ItemBorder_DragOver(object sender, DragEventArgs e)
        {
            if (e.Data.GetDataPresent("TodoItem"))
            {
                e.Effects = DragDropEffects.Move;
                if (sender is Border b)
                {
                    b.BorderBrush = Application.Current.TryFindResource("AccentFillBrush") as Brush ?? Brushes.DodgerBlue;
                }
                e.Handled = true;
            }
        }

        private void ItemBorder_DragLeave(object sender, DragEventArgs e)
        {
            if (sender is Border b)
            {
                b.BorderBrush = Brushes.Transparent;
            }
        }

        private void ItemBorder_Drop(object sender, DragEventArgs e)
        {
            if (sender is Border b)
            {
                b.BorderBrush = Brushes.Transparent;
            }

            if (e.Data.GetDataPresent("TodoItem") && sender is Border targetBorder && targetBorder.DataContext is TodoItem targetItem && _partition != null)
            {
                // 与 mac 端对齐：行被移出重建前，先把正在进行的编辑提交落盘，
                // 否则拖动排序销毁容器时编辑会随容器一起丢。
                CommitActiveEdit();
                string sourceId = (string)e.Data.GetData("TodoItem");
                if (sourceId != targetItem.Id)
                {
                    var sourceItem = _partition.Todos.FirstOrDefault(t => t.Id == sourceId);
                    if (sourceItem != null)
                    {
                        int fromIdx = _partition.Todos.IndexOf(sourceItem);
                        int toIdx = _partition.Todos.IndexOf(targetItem);
                        if (fromIdx >= 0 && toIdx >= 0 && fromIdx != toIdx)
                        {
                            _partition.Todos.RemoveAt(fromIdx);
                            _partition.Todos.Insert(toIdx, sourceItem);
                            UpdateView();
                            _onDataChanged?.Invoke();
                            e.Handled = true;
                        }
                    }
                }
            }
        }

        private static T? FindVisualParent<T>(DependencyObject child) where T : DependencyObject
        {
            var parent = VisualTreeHelper.GetParent(child);
            while (parent != null)
            {
                if (parent is T typed) return typed;
                parent = VisualTreeHelper.GetParent(parent);
            }
            return null;
        }

        private void UserControl_DragOver(object sender, DragEventArgs e)
        {
            if (e.Data.GetDataPresent(DataFormats.FileDrop))
            {
                e.Effects = DragDropEffects.Copy;
                e.Handled = true;
            }
        }

        private void UserControl_Drop(object sender, DragEventArgs e)
        {
            if (e.Data.GetDataPresent(DataFormats.FileDrop) && _partition != null)
            {
                string[] files = (string[])e.Data.GetData(DataFormats.FileDrop);
                foreach (string f in files)
                {
                    string name = Path.GetFileName(f);
                    _partition.Todos.Add(new TodoItem
                    {
                        Id = Guid.NewGuid().ToString(),
                        Text = $"处理: {name}",
                        Completed = false,
                        Priority = "high"
                    });
                }
                UpdateView();
                _onDataChanged?.Invoke();
            }
        }
    }
}
