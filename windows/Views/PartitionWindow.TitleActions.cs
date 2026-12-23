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
        // MARK: - 标题按钮操作
        private void Pin_Click(object sender, RoutedEventArgs e)
        {
            // 置顶改的是窗口层级（可见行为的一部分），算「改变分区自己」——
            // 锁定时一并拦下，与 mac 的 `setPinned` 和 Electron 的 `togglePin` 同源。
            if (BlockedByLock(Model.IsAlwaysOnTop ? "取消置顶" : "置顶")) return;
            Model.IsAlwaysOnTop = !Model.IsAlwaysOnTop;
            UpdateWindowLevel();
            AfterModelChanged();
        }

        private void Lock_Click(object sender, RoutedEventArgs e)
        {
            Model.IsLocked = !Model.IsLocked;
            AfterModelChanged();
        }

        private void Collapse_Click(object sender, RoutedEventArgs e) => ToggleCollapse();

        /// <summary>折叠 / 展开。标题栏按钮和双击标题栏空白处共用。</summary>
        private void ToggleCollapse()
        {
            if (BlockedByLock(Model.IsCollapsed ? "展开" : "折叠")) return;
            Model.IsCollapsed = !Model.IsCollapsed;

            // 与 mac 基线同口径：0.28s PeekEase 曲线（起步就有位移、收尾平缓）。
            // ⚠️ 两个必须压住的副作用（收敛在 AnimateHeightTo / CollapseAnimationState 里）：
            //  1) 动画期间 MinHeight 先降到 40 —— 展开时若下限还是用户最小值(≥140)，
            //     从 40 起步的头几帧会被钳到下限，动画会「先跳一下再长」。
            //  2) _collapseAnim.IsAnimating 压住 OnSizeChanged 写盘 / 磁吸 —— 每帧落盘会把中间
            //     高度存进配置，下次启动分区就停在半路。动画结束再按最终态恢复下限。
            // A 与 B+C 的几何全程不变，只有裁切窗口的圆角底边逐帧揭示（见 ApplyRevealClip）。
            AnimateHeightTo(Model.IsCollapsed ? PartitionMetrics.HeaderHeight : ExpandedWindowHeight);
            AfterModelChanged();
        }

        /// <summary>分区设置（⚙）。</summary>
        private void Settings_Click(object sender, RoutedEventArgs e)
        {
            // 设置面板**不因锁定而禁用**：它是用户查清「哪一层锁着」的入口，
            // 面板内的尺寸控件会自行按锁定状态禁用并写明原因。
            bool applied = PartitionSettingsDialog.Edit(
                Model,
                _config,
                onApplied: ApplyModelToWindow);

            if (applied) Host?.AfterPartitionSettingsChanged(this);
        }

        private void Delete_Click(object sender, RoutedEventArgs e)
        {
            if (BlockedByLock("删除")) return;

            if (Model.Type == "invoice")
            {
                string folder = Model.FolderPath ?? "";
                var choice = MessageBox.Show(
                    "移除发票分区「" + Model.Title + "」？\n\n是：同时删除该分区目录里的发票文件\n否：只移除分区，保留文件\n取消：不删除"
                    + (string.IsNullOrWhiteSpace(folder) ? "" : "\n\n归档位置：\n" + folder),
                    "移除发票分区", MessageBoxButton.YesNoCancel, MessageBoxImage.Question);
                if (choice == MessageBoxResult.Cancel) return;
                if (choice == MessageBoxResult.Yes && !string.IsNullOrWhiteSpace(folder))
                {
                    try
                    {
                        var names = (Model.Invoices ?? new System.Collections.Generic.List<InvoiceItem>())
                            .Select(item => item.FileName ?? "")
                            .Where(name => !string.IsNullOrWhiteSpace(name));
                        InvoiceStore.DeleteZoneFiles(folder, InvoiceStore.AppSupportDirectory(), names);
                    }
                    catch (Exception ex) { MessageBox.Show(ex.Message, "删除发票文件"); return; }
                }
                _config.Partitions.Remove(Model);
                _config.Save();
                Host?.AfterPartitionRemoved(Model.Id);
                Close();
                if (choice == MessageBoxResult.No && !string.IsNullOrWhiteSpace(folder))
                {
                    var open = MessageBox.Show("发票文件已保留。\n归档位置：\n" + folder + "\n\n要打开这个文件夹吗？",
                        "发票文件已保留", MessageBoxButton.YesNo, MessageBoxImage.Information);
                    if (open == MessageBoxResult.Yes)
                    {
                        try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(folder) { UseShellExecute = true }); }
                        catch { }
                    }
                }
                return;
            }

            var res = MessageBox.Show("确定要移除该分区吗？\n（此操作仅移除分区视窗，不会删除本地任何物理文件）",
                                      "移除分区", MessageBoxButton.OKCancel, MessageBoxImage.Question);
            if (res == MessageBoxResult.OK)
            {
                _config.Partitions.Remove(Model);
                _config.Save();
                Host?.AfterPartitionRemoved(Model.Id);
                Close();
            }
        }

        /// <summary>
        /// 关闭此分区：只隐藏窗口，不删分区数据（区别于 DeleteBtn 的「移除分区」）。
        /// 隐藏态是内存态、不落盘，重启自动恢复；托盘「显示所有分区」可随时召回。
        /// 不受锁定拦截 —— 隐藏是视图操作，跟「显示/隐藏本屏分区」同一层，
        /// 锁定时连窗口都收不起来会让用户以为按钮坏了。
        /// </summary>
        private void CloseBtn_Click(object sender, RoutedEventArgs e)
        {
            _config.SetPartitionHidden(Model.Id, true);
            FadeOut(120);
            Host?.OnPartitionHiddenChanged();
        }

        /// <summary>把模型里的尺寸 / 置顶 / 折叠状态套回窗口（设置面板点「完成」后调用）。</summary>
        private void ApplyModelToWindow()
        {
            CancelHeightAnimation();   // 动画时钟优先级高于本地值，不掐掉会覆盖下面写的 Height
            Width = Model.Width > 0 ? Model.Width : LayoutEngine.DefaultPartitionWidth;
            Height = Model.IsCollapsed ? PartitionMetrics.HeaderHeight : ExpandedWindowHeight;
            ApplySectionGeometry();    // 设置面板可能改了高度 → 固定几何按新展开态重算一次
            ApplyMinHeight();
            UpdateWindowLevel();
            _config.Save();
            // ⚠️ 外观里改的「背景色」由 ApplyCardBackground 负责，RefreshChrome 只管标题/正文。
            // Config.Save() 不会触发 OnConfigChanged（自己写盘被时间窗 + 内容比对挡掉），
            // 少了这一行就变成「点完成没反应、要重启或切主题才变色」。
            ApplyCardBackground();
            RefreshChrome();
            (ContentHost.Content as InvoiceView)?.BindData(Model, () => { _config.Save(); RefreshChrome(); });
        }

        /// <summary>
        /// 按模型复原**位置与尺寸**（唤醒后用：睡眠期间系统可能自行改过窗口几何，
        /// 而「显示器几何没变」时既有重摆逻辑不会触发 —— 表现就是开屏后分区大小变了）。
        /// 配置由拖动实时回写，永远是最新的，按它复原无损。
        /// </summary>
        public void SyncGeometryFromModel()
        {
            CancelHeightAnimation();
            Width = Model.Width > 0 ? Model.Width : LayoutEngine.DefaultPartitionWidth;
            Height = Model.IsCollapsed ? PartitionMetrics.HeaderHeight : ExpandedWindowHeight;
            ApplySectionGeometry();
            ApplyMinHeight();
            PlaceForAlign(Model.X, Model.Y);
            RefreshChrome();
        }

        /// <summary>
        /// 按 <see cref="PartitionModel.IsCollapsed"/> 套用折叠态（折叠时高度收到 40）。
        /// </summary>
        public void ApplyCollapsedState()
        {
            CancelHeightAnimation();
            Height = Model.IsCollapsed ? PartitionMetrics.HeaderHeight : ExpandedWindowHeight;
            ApplySectionGeometry();    // 自适应改过 Model.Height，固定几何必须跟着定稿
            ApplyMinHeight();
            ApplyRevealClip();         // 无动画的瞬时复原：Clip 也要立刻对上新高度
            RefreshChrome();
        }

        /// <summary>应用布局预设：位置与尺寸一起落定（调用方已确认该分区未被锁定）。</summary>
        public void ApplyPresetGeometry(double x, double y, double width, double height)
        {
            CancelHeightAnimation();
            Model.Width = Math.Max(160.0, width);
            Model.Height = Math.Max(140.0, height);
            Model.IsCollapsed = false;   // 预设记的是「展开态下的尺寸」，恢复即展开
            // 预设把宽度归回它记录的值 → 解除「手动固定」标记（与对齐同一语义）
            Model.IsCustomWidth = false;
            Width = Model.Width;
            Height = ExpandedWindowHeight;
            ApplySectionGeometry();
            ApplyMinHeight();          // CancelHeightAnimation 不再代劳下限恢复
            PlaceForAlign(x, y);
            RefreshChrome();
        }

        /// <summary>
        /// 用户设置的「分区最小高度」在本屏的**实际生效值**（夹上限后）。
        /// 全局偏好设置的是用户意图，落到某一块屏幕上还要再夹一次「屏幕可用高 - 60」。
        /// </summary>
        private double UserMinHeight()
            => PartitionMetrics.ClampedUserMinHeight(_config.MinPartitionHeight, CurrentWorkArea.Height);

        /// <summary>
        /// 把「分区最小高度」应用到窗口的缩放下限（此前是 XAML 里写死的 <c>MinHeight="40"</c>，
        /// 于是设了 300 的用户照样能把分区拖成 40 高 —— 设置形同虚设）。
        ///
        /// ⚠️ **折叠态必须降回 40**：折叠窗口本身就只有标题栏那么高，
        /// 照搬下限会把折叠起来的分区硬撑开。
        /// </summary>
        private void ApplyMinHeight()
        {
            MinHeight = Model.IsCollapsed ? PartitionMetrics.HeaderHeight : Math.Max(40.0, UserMinHeight());
        }

    }
}
