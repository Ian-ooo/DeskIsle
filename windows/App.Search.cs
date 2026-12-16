using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Threading;
using System.Windows;
using System.Windows.Forms;
using System.Windows.Interop;
using System.Windows.Threading;
using DeskIsle.Controls;
using DeskIsle.Models;
using DeskIsle.Native;
using DeskIsle.Services;
using DeskIsle.Views;
using Application = System.Windows.Application;

namespace DeskIsle
{
    public partial class App : Application
    {
        // MARK: - 全局搜索

        /// <summary>打开全局搜索面板（顶栏按钮 / 托盘菜单 / 全局热键三个入口共用）。</summary>
        public void OpenGlobalSearch()
        {
            GlobalSearchWindow.Open(_config, RevealPartition);
        }

        /// <summary>把某个分区窗口唤到最前（搜索结果 / 托盘恢复用）。</summary>
        public void RevealPartition(string partitionId)
        {
            var win = _partitionWindows.FirstOrDefault(w => w.Model.Id == partitionId);
            if (win == null) return;
            // 被单独关闭的分区，一旦通过搜索或托盘定位就自动取消隐藏。
            _config.SetPartitionHidden(partitionId, false);
            win.FadeIn(120);   // FadeIn 内部判定：已可见不闪，淡出动画中被取消也能救回
            win.ActivateAsNormalWindow();
            win.Activate();
            OnPartitionHiddenChanged();
        }

        /// <summary>标题栏「关闭此分区」后调用：同步托盘菜单里恢复项的可用状态。</summary>
        public void OnPartitionHiddenChanged()
        {
            if (_showAllMenuItem != null)
                _showAllMenuItem.Enabled = _config.HiddenPartitionCount > 0;
            _config.PruneHiddenPartitions(_config.Partitions.Select(p => p.Id));
        }

        /// <summary>托盘「显示所有分区」：把被单独关闭的分区全部召回。</summary>
        public void ShowAllPartitions()
        {
            _config.ClearHiddenPartitions();
            foreach (var win in _partitionWindows)
            {
                // 按屏幽灵模式仍然优先：本屏整体隐藏时不该把分区弹出来。
                if (_config.IsScreenHidden(win.ScreenId)) continue;
                win.FadeIn(120);   // FadeIn 内部判定：已可见不闪，淡出动画中被取消也能救回
            }
            OnPartitionHiddenChanged();
        }

    }
}
