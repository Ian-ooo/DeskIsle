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
        // MARK: - 边缘自适应与重置
        /// <summary>
        /// 自适应内容高度：**只改高度，宽度保持当前值**。
        /// 「自适应高度」功能（标题栏按钮 / 双击右下角）已整体移除 ——
        /// 外接多显示器下按屏重算标准宽度会和用户手动拖好的宽度打架，故不再提供任何重置宽度的入口。
        /// 仅保留双击右边缘的 <see cref="ResetWidth"/>（语义独立、只重置宽度不改高度）。
        /// <paramref name="silent"/> = true 时锁定态下不弹提示
        /// （用于批量菜单等已有其他反馈的场合，避免提示叠两条）。
        /// <paramref name="expandIfCollapsed"/> = 折叠中的分区是否**顺势展开**：
        /// 只有「用户显式点自适应」的入口才传 true（标题栏自适应按钮、
        /// 双击底边）—— 他想看内容，展开符合预期；
        /// 分区设置面板与 mac 端一致，不提供自适应入口；
        /// 而「所有分区自适应高度」批量必须保持折叠，否则一次操作把所有折叠分区全展开。
        /// </summary>
        public void AutoFit(bool silent = false, bool expandIfCollapsed = false)
        {
            if (IsLockedHere)
            {
                if (!silent) BlockedByLock("自适应高度");
                return;
            }

            // 内容高度口径全部集中在 PartitionMetrics（与视图侧的 padding / 行高一一对应）。
            // ⚠️ 修复前 portal / 未知类型一律是写死的 240 —— 一个装了 50 个文件的
            // 映射文件夹点「自适应高度」只有 240 高，内容被裁掉大半；而只有 3 个文件时又空出一大截。
            int todoUncompleted = Model.Todos.Count(t => !t.Completed);
            int todoCompleted = Model.Todos.Count(t => t.Completed);
            string todoMode = Model.TodoFilterMode ?? "all";
            if (todoMode == "active") todoCompleted = 0;
            if (todoMode == "completed") todoUncompleted = 0;

            double contentH = Model.Type switch
            {
                "todo" => todoMode == "completed"
                    ? PartitionMetrics.TodoContentHeight(todoCompleted)
                    : PartitionMetrics.TodoContentHeight(
                        todoUncompleted,
                        todoCompleted,
                        Model.IsCompletedCollapsed),
                // 便签按**内容逐行**算（与 mac / Electron 同源的口径，见 Services/PartitionMetrics.cs）。
                // ⚠️ 修复前这里是写死的 `Math.Clamp(180, 160, 600)` —— 一份 21 行的账号清单
                // 点「自适应高度」永远只有 180 高，内容被裁掉大半，用户会认为该功能坏了。
                "notes" => PartitionMetrics.NotesContentHeight(Model.NoteContent, Model.Width),
                "portal" => Model.ViewMode == "list"
                    ? PartitionMetrics.ListContentHeight(_entryCountProvider?.Invoke() ?? 0)
                    : PartitionMetrics.GridContentHeight(_entryCountProvider?.Invoke() ?? 0),
                "invoice" => InvoiceAutoFitHeight(),
                _ => 120
            };

            // 夹取口径走 `PartitionMetrics.WindowHeight` —— 不再在这里手抄一遍
            // （mac 的 `autoFitHeight` 踩过同一个坑：手抄版与共用版差一个 `max(minHeight, …)`）。
            // 下限用**用户设置的最小高度**（缺省时 PartitionMetrics 退回自己的物理下限），
            // 并夹一层上限：填了 5000 也不能把窗口顶得比屏幕还高。
            //
            // ⚠️ 上限不能用「工作区高 − 60」这种老启发式：它隐含「窗口顶 = 工作区顶」，
            // 但实际顶部还要给顶栏留 TopMargin（76/16）、底部要留 Margin —— 撑满时
            // 窗口底部必然压进任务栏（mac 同款教训，主屏必现）。
            double fitBand = CurrentWorkArea.Height - TopMargin - LayoutEngine.Margin;
            double minH = PartitionMetrics.ClampedUserMinHeight(UserMinHeight(), fitBand);
            double estHeight = PartitionMetrics.WindowHeight(contentH, fitBand, minH);

            // ⚠️ 折叠态默认**保持折叠**：此前这里无条件写 `IsCollapsed = false`，
            // 于是跑一次「所有分区自适应高度」会把所有折叠中的分区一次性全部展开 ——
            // 折叠本来就是为了省地方。保持折叠时只更新「存储的展开高度」（下次展开即生效），
            // 屏幕上的窗口仍是标题栏高度（40）；只有显式入口才顺势展开。
            bool wasCollapsed = Model.IsCollapsed;
            Model.Height = estHeight;
            if (wasCollapsed && expandIfCollapsed) Model.IsCollapsed = false;
            ApplyCollapsedState();          // 折叠 → 40；展开 → estHeight（含缩放下限刷新）

            // ⚠️ 自适应后必须夹回本屏工作区（mac 的 `autoFitHeight` 有这一步，本端此前没有）：
            // 只改高度、不收位置的话，靠近底边的分区长高后下半截会掉到工作区外面。
            if (!Model.IsCollapsed) ClampIntoWorkArea(estHeight);

            AfterModelChanged();
        }

        /// <summary>
        /// 把窗口收回到**本屏工作区**内（自适应长高 / 变宽后靠边的分区可能越界）。
        ///
        /// 与 mac <c>autoFitHeight</c> 的 x / y 夹取同口径：左右留 <see cref="LayoutEngine.Margin"/>，
        /// 顶部留给顶栏（<see cref="TopMargin"/>），底部留 <see cref="LayoutEngine.Margin"/>。
        ///
        /// ⚠️ 改写位置期间必须抑制磁吸（<see cref="_programmaticMoveCount"/>）：
        /// <c>LocationChanged</c> 每帧都会触发，照常磁吸会把自适应结果二次挪走。
        /// </summary>
        private void ClampIntoWorkArea(double height)
        {
            var wa = CurrentWorkArea;
            double maxLeft = wa.Right - Width - LayoutEngine.Margin;
            double maxTop = wa.Bottom - height - LayoutEngine.Margin;
            double left = Math.Max(wa.Left + LayoutEngine.Margin, Math.Min(Left, maxLeft));
            double top = Math.Max(wa.Top + TopMargin, Math.Min(Top, maxTop));
            if (Math.Abs(left - Left) < 0.5 && Math.Abs(top - Top) < 0.5) return;

            _programmaticMoveCount++;
            try
            {
                Left = left;
                Top = top;
                Model.X = left;
                Model.Y = top;
            }
            finally
            {
                if (_programmaticMoveCount > 0) _programmaticMoveCount--;
            }
        }

        public void ResetWidth(double width = LayoutEngine.DefaultPartitionWidth)
        {
            if (IsLockedHere) return;   // 该入口只来自双击右边缘，而那条路径已被 WndProc 拦住，这里兜底
            Width = width;
            Model.Width = width;
            // 双击右缘 = 显式重置宽度 → 解除「手动固定」标记
            //（DefaultPartitionWidth 不在预设表里，重映射本就不会命中，清标记纯为语义干净）
            Model.IsCustomWidth = false;
            AfterModelChanged();
        }

        double InvoiceAutoFitHeight()
        {
            string filter = Model.InvoiceFilter ?? "all";
            var visible = InvoiceCatalog.Visible(Model.Invoices, filter, "", "date", Model.InvoiceSortOrder);
            if (filter == "all")
            {
                int reimbursed = visible.Count(i => i.Reimbursed);
                return PartitionMetrics.InvoiceContentHeight(
                    visible.Count - reimbursed,
                    reimbursed,
                    Model.IsReimbursedCollapsed);
            }
            return PartitionMetrics.InvoiceContentHeight(visible.Count);
        }

    }
}
