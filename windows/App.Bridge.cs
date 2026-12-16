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
        // MARK: - 跨模块联动

        /// <summary>某个分区的模型状态变了（锁定 / 置顶 / 折叠）→ 刷新顶栏的聚合高亮。</summary>
        public void OnPartitionStateChanged()
        {
            UpdateAllTopBars();
            RefreshPartitionChrome();
        }

        /// <summary>分区设置面板点「完成」后的收尾。</summary>
        public void AfterPartitionSettingsChanged(PartitionWindow win)
        {
            // 分区可能刚被改名 / 改尺寸 / 改了置顶 → 顶栏与标题栏都要重算
            _ = win;
            UpdateAllTopBars();
            RefreshPartitionChrome();

        }

        /// <summary>某个分区被移除后清掉残留状态（搜索缓存）。</summary>
        ///
        /// ⚠️ 这里**没有**「从选择集移除」的对应步骤：多选批量操作在 mac 端（唯一功能基线）
        /// 根本不存在，全仓库搜不到任何选择集 / 批量条的实现。
        /// 历史遗留：此处曾有一行 `_selectedIds.Remove(id);`，而 `_selectedIds` **从未被声明**
        /// —— 是个悬空标识符，会直接导致 `dotnet build` 编译失败（CS0103）。
        /// 对照 mac 基线后确认为移植残留，已删除。
        public void AfterPartitionRemoved(string id)
        {
            _config.SetPartitionHidden(id, false);   // 分区已删，隐藏态无意义
            OnPartitionHiddenChanged();
            UpdateAllTopBars();
            GlobalSearchWindow.InvalidateDirectoryCache();
        }

        private void OnConfigUpdated()
        {
            UpdateAllTopBars();
        }

    }
}
