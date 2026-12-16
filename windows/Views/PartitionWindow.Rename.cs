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
        // MARK: - 标题行内重命名 (限制 10 汉字)
        private void TitleArea_MouseDown(object sender, MouseButtonEventArgs e)
        {
            if (e.ClickCount != 2) return;
            BeginTitleRename();
        }

        /// <summary>
        /// 进入标题行内重命名。两个入口共用一个实现：
        /// ① 标题栏不是 HTCAPTION 时走 WPF 的 <c>TitleArea_MouseDown</c>；
        /// ② 是 HTCAPTION 时双击只发「非客户区」消息，由 WndProc 转发到这里。
        /// </summary>
        private void BeginTitleRename()
        {
            if (BlockedByLock("重命名")) return;

            TitleDisplay.Visibility = Visibility.Collapsed;
            TitleEditBox.Visibility = Visibility.Visible;
            TitleEditBox.Text = TitleDisplay.Text;
            TitleEditBox.Focus();
            TitleEditBox.SelectAll();
        }

        private void TitleEditBox_KeyDown(object sender, KeyEventArgs e)
        {
            if (e.Key == Key.Enter)
            {
                CommitTitle();
            }
            else if (e.Key == Key.Escape)
            {
                CancelTitle();
            }
        }

        private void TitleEditBox_LostFocus(object sender, RoutedEventArgs e)
        {
            CommitTitle();
        }

        private void CommitTitle()
        {
            if (TitleEditBox.Visibility != Visibility.Visible) return;
            string clean = TitleEditBox.Text.Trim();
            if (clean.Length > 10) clean = clean[..10];
            if (string.IsNullOrEmpty(clean)) clean = TitleDisplay.Text;

            Model.Title = PartitionTitle.Compose(IconText.Text, clean);
            TitleDisplay.Text = clean;
            TitleEditBox.Visibility = Visibility.Collapsed;
            TitleDisplay.Visibility = Visibility.Visible;

            _config.Save();
        }

        private void CancelTitle()
        {
            TitleEditBox.Visibility = Visibility.Collapsed;
            TitleDisplay.Visibility = Visibility.Visible;
        }

    }
}
