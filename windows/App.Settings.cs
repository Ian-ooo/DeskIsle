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
        // MARK: - 新建 / 设置

        /// <summary>
        /// 新建分区。分区会创建在**触发操作的显示器**上（默认 = 光标所在屏），
        /// 并只重排该屏布局，其他显示器不受影响。
        /// </summary>
        public void OpenNewPartitionDialog(System.Windows.Forms.Screen? target = null)
        {
            var screen = MonitorService.PrimaryScreen();
            _ = target;
            var sid = MonitorService.DeviceIdOf(screen);

            // 取一个已在目标屏上的窗口做 DPI 换算参考（多屏缩放不同）
            System.Windows.Media.Visual? anchor = _partitionWindows.FirstOrDefault(w => w.ScreenId == sid);
            if (anchor == null && _topBarWindows.Count > 0) anchor = _topBarWindows.Values.First();

            var workArea = MonitorService.WorkingAreaDIP(screen, anchor);

            var dlg = new NewPartitionDialog(_config);
            MonitorService.CenterOnPrimary(dlg);
            if (dlg.ShowDialog() == true && dlg.ResultPartition != null)
            {
                var model = dlg.ResultPartition;

                // 初始位置给一个安全起点（与排版基准同口径），随后立即按当前排版模式重排
                model.X = workArea.Left + LayoutEngine.Margin;
                model.Y = workArea.Top + (_config.ShowTopBarFor(sid) ? 76.0 : 16.0);
                // 记录所属显示器：重启后仍归到这块屏（按屏对齐 / 按屏显隐）
                model.ScreenId = sid;

                if (model.Type == "invoice")
                {
                    try
                    {
                        if (!string.IsNullOrWhiteSpace(model.FolderPath))
                            model.FolderPath = InvoiceStore.EnsureDirectory(model.FolderPath);
                        else
                            model.FolderPath = InvoiceStore.CreateZoneDirectory(InvoiceStore.AppSupportDirectory(), model.Id);
                        model.Invoices ??= new System.Collections.Generic.List<InvoiceItem>();
                    }
                    catch (Exception ex)
                    {
                        System.Windows.MessageBox.Show("无法创建发票目录：" + ex.Message, "新建分区");
                        return;
                    }
                }

                _config.Partitions.Add(model);
                _config.Save();

                var win = new PartitionWindow(model, _config);
                _partitionWindows.Add(win);
                win.Show();

                // 与 macOS / Electron 一致：新建后立即按当前对齐模式重排，
                // 但**只重排该分区所在的那块屏**。
                AlignPartitions(_config.AlignModeFor(sid), MonitorService.ScreenOf(win));
                win.RefreshChrome();
                GlobalSearchWindow.InvalidateDirectoryCache();
            }
        }

        public void OpenSettingsDialog()
        {
            var dlg = new SettingsDialog(_config, () =>
            {
                RebuildPartitionWindows();
                UpdateAllTopBars();
                ApplyHotkeySettings();
                GlobalSearchWindow.InvalidateDirectoryCache();
            });
            MonitorService.CenterOnPrimary(dlg);
            dlg.ShowDialog();

            // 设置面板里可能加了 / 删了布局预设，托盘菜单下次下拉时会自行重建，
            // 这里只需刷新「全局搜索」的快捷键显示。
            UpdateSearchShortcutDisplay();
        }

    }
}
