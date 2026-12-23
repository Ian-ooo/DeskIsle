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
        // MARK: - 折叠悬停预览 (Hover Peek) 与弹簧感应展开 (Spring-Loaded Folders)
        private DispatcherTimer? _springLoadHeaderTimer;

        /// <summary>悬停预览的唯一入口：展开内容，并抬到点击层下面。前面已有分区挡住光标时不抬。</summary>
        private void BeginHoverPeek()
        {
            if (_isHoverPeeked || !Model.IsCollapsed) return;
            if (CoveredByFrontPartition()) return;

            // ⚠️ 用户「折叠后立刻把鼠标放上来」时，上一段 280ms 高度动画可能还挂在
            // HeightProperty 上：动画优先级高于本地值，会把刚撑开的高度每帧拉回 40。
            // AnimateHeightTo 内含统一掐断入口（状态机复位 + 钉住当前中间高度），
            // 新动画从当前可见高度平滑接续，不会「闪一下就没」。
            _springLoadHeaderTimer?.Stop();
            _springLoadHeaderTimer = null;
            _isHoverPeeked = true;

            // 层级切换必须在高度动画**之前**完成（与收起方向对称，mac 同口径）：
            // 改层级会让系统重排窗口，与高度动画错拍会出现位置漂移 / 圆角跳变。
            RaiseForHoverPeek();
            // ⚠️ 不能直接用 Math.Max(Model.Height, 200)：折叠分区常停在屏幕下缘，
            // 直接撑开会掉出工作区 / 压进任务栏。按当前工作区夹一次（纯逻辑见 HoverPeekHeight）。
            var wa = CurrentWorkArea;
            AnimateHeightTo(PartitionMetrics.HoverPeekHeight(
                ExpandedWindowHeight, Top, wa.Bottom, LayoutEngine.Margin));
        }

        /// <summary>悬停预览的唯一出口：收起内容 + 恢复原本层级。</summary>
        private void EndHoverPeek()
        {
            if (!_isHoverPeeked) return;
            _isHoverPeeked = false;
            _springLoadHeaderTimer?.Stop();
            _springLoadHeaderTimer = null;
            // spring-load 拖拽预览会把图标改成「展开」字形，普通鼠标离开同样要还原，
            // 否则折叠分区会顶着一枚展开图标，看起来像状态错了。
            CollapseBtn.Content = "\uE70D";
            // 层级先恢复、再跑高度动画（与展开方向对称）。B+C 不再卸载，
            // 只由裁切窗口在 280ms 里逐帧收掉：不会出现「内容先没、空窗再缩」的闪白。
            RestoreAfterHoverPeek();
            AnimateHeightTo(PartitionMetrics.HeaderHeight);
        }

        private void Window_MouseEnter(object sender, MouseEventArgs e)
        {
            // 悬停预览只是**临时展开看一眼**，不改折叠态、也不落盘，
            // 因此锁定态下照常工作（「锁了就看不了内容」是无谓的惩罚）。
            if (Model.IsCollapsed && _config.HoverPreview) BeginHoverPeek();
        }

        private void Window_MouseLeave(object sender, MouseEventArgs e)
        {
            EndHoverPeek();
        }

        private void Window_DragLeave(object sender, DragEventArgs e)
        {
            var pos = e.GetPosition(this);
            if (pos.X < 0 || pos.Y < 0 || pos.X >= ActualWidth || pos.Y >= ActualHeight)
            {
                _springLoadHeaderTimer?.Stop();
                _springLoadHeaderTimer = null;
                EndHoverPeek();
            }
        }

        private void Header_DragOver(object sender, DragEventArgs e)
        {
            if (e.Data.GetDataPresent(DataFormats.FileDrop))
            {
                e.Effects = DragDropEffects.Copy | DragDropEffects.Move;
                e.Handled = true;

                if (Model.IsCollapsed && !_isHoverPeeked && _springLoadHeaderTimer == null)
                {
                    _springLoadHeaderTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(450) };
                    _springLoadHeaderTimer.Tick += (_, _) =>
                    {
                        _springLoadHeaderTimer?.Stop();
                        _springLoadHeaderTimer = null;
                        if (Model.IsCollapsed)
                        {
                            BeginHoverPeek();
                            CollapseBtn.Content = "\uE70E";
                        }
                    };
                    _springLoadHeaderTimer.Start();
                }
            }
            else
            {
                e.Effects = DragDropEffects.None;
            }
        }

        private void Header_DragLeave(object sender, DragEventArgs e)
        {
            _springLoadHeaderTimer?.Stop();
            _springLoadHeaderTimer = null;
        }

        private void Header_Drop(object sender, DragEventArgs e)
        {
            _springLoadHeaderTimer?.Stop();
            _springLoadHeaderTimer = null;

            // 密码遮挡分区不接受拖入 —— 否则可以往看不见的分区里塞文件。
            if (PasscodeState.Instance.IsLocked(Model.Id, Model))
            {
                e.Handled = true;
                return;
            }

            EndHoverPeek();

            if (!e.Data.GetDataPresent(DataFormats.FileDrop)) return;
            var paths = e.Data.GetData(DataFormats.FileDrop) as string[];
            if (paths == null || paths.Length == 0) return;

            if (Model.Type == "portal")
            {
                if (!string.IsNullOrEmpty(Model.FolderPath) && Directory.Exists(Model.FolderPath))
                {
                    FolderDrop.OnDrop(e, Model.FolderPath, () => (ContentHost.Content as PortalView)?.ReloadItems());
                }
            }
            else if (Model.Type == "notes")
            {
                string addition = string.Join(Environment.NewLine, paths);
                Model.NoteContent = string.IsNullOrEmpty(Model.NoteContent) ? addition : Model.NoteContent + Environment.NewLine + addition;
                _config.Save();
                (ContentHost.Content as NotesView)?.BindData(Model, () => _config.Save());
                e.Handled = true;
            }
            else if (Model.Type == "invoice")
            {
                if (e.Data.GetData(DataFormats.FileDrop) is string[] invoicePaths)
                {
                    (ContentHost.Content as InvoiceView)?.ImportPaths(invoicePaths);
                    e.Handled = true;
                }
            }
            else if (Model.Type == "todo")
            {
                Model.Todos ??= new List<TodoItem>();
                foreach (var p in paths)
                {
                    string name = Path.GetFileName(p);
                    if (!string.IsNullOrEmpty(name))
                    {
                        Model.Todos.Add(new TodoItem { Text = name, Completed = false });
                    }
                }
                _config.Save();
                (ContentHost.Content as TodoView)?.BindData(Model, () => { _config.Save(); RefreshChrome(); });
                e.Handled = true;
            }
        }

    }
}
