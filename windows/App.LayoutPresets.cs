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
        // MARK: - 布局预设

        private void SaveLayoutPresetInteractive()
        {
            var screen = MonitorService.ScreenUnderCursor();
            var sid = MonitorService.DeviceIdOf(screen);
            int count = _partitionWindows.Count(w => w.ScreenId == sid);

            if (count == 0)
            {
                ToastWindow.ShowToast("本屏还没有分区，无法保存布局预设",
                    "先把光标移到有分区的那块屏，或新建一个分区", warn: false);
                return;
            }

            string defaultName = $"{AlignModeLabel(_config.AlignModeFor(sid))} · {DateTime.Now:MM-dd HH:mm}";
            string? input = TextPromptDialog.Prompt(
                "保存布局预设",
                $"把本屏 {count} 个分区的位置与尺寸存成一份命名快照（同名会覆盖）",
                defaultName,
                "保存");

            if (string.IsNullOrWhiteSpace(input)) return;
            string name = input!.Trim();

            if (SaveLayoutPreset(name, out string error))
            {
                ToastWindow.ShowToast($"已保存布局预设「{name}」", $"{count} 个分区的位置与尺寸已记录", warn: false);
            }
            else
            {
                ToastWindow.ShowToast("保存布局预设失败", error);
            }
        }

        /// <summary>
        /// 把「光标所在屏」上分区的当前布局存成命名预设（同名覆盖）。
        /// 设置面板与托盘菜单共用此入口 —— 命名方式不同，落盘逻辑只此一处。
        /// </summary>
        public bool SaveLayoutPreset(string name, out string error)
        {
            error = string.Empty;
            name = (name ?? string.Empty).Trim();
            if (name.Length == 0)
            {
                error = "预设名称不能为空";
                return false;
            }

            string sid = MonitorService.DeviceIdOf(MonitorService.ScreenUnderCursor());
            var wins = _partitionWindows.Where(w => w.ScreenId == sid).ToList();
            if (wins.Count == 0)
            {
                error = "本屏还没有分区，无法保存布局预设";
                return false;
            }

            var presets = _config.GetLayoutPresets();
            presets.RemoveAll(p => string.Equals(p.Name, name, StringComparison.OrdinalIgnoreCase));
            presets.Add(new LayoutPreset
            {
                Name = name,
                ScreenId = sid,
                AlignMode = _config.AlignModeFor(sid),
                SavedAtMs = DateTimeOffset.Now.ToUnixTimeMilliseconds(),
                Entries = wins.Select(w => new LayoutPresetEntry
                {
                    Id = w.Model.Id,
                    X = w.Model.X,
                    Y = w.Model.Y,
                    Width = w.Model.Width,
                    Height = w.Model.Height
                }).ToList()
            });
            _config.SetLayoutPresets(presets);
            return true;
        }

        /// <summary>应用布局预设：只动**没被锁定**的分区，并把它夹回可视范围。</summary>
        public void ApplyLayoutPreset(LayoutPreset preset)
        {
            if (preset == null || preset.Entries.Count == 0) return;

            // 优先用预设自己所属的那块屏（同屏恢复才是原意）；
            // 那块屏已经不在了才退到光标所在屏。
            var targetScreen = MonitorService.AllScreens()
                                    .FirstOrDefault(s => MonitorService.DeviceIdOf(s) == preset.ScreenId)
                                ?? MonitorService.ScreenUnderCursor();
            string targetSid = MonitorService.DeviceIdOf(targetScreen);

            // 取一个目标屏上的窗口做 DPI 换算参考（多屏缩放不同）
            System.Windows.Media.Visual? reference = null;
            foreach (var w in _partitionWindows)
            {
                if (w.ScreenId == targetSid) { reference = w; break; }
            }
            if (reference == null) reference = _partitionWindows.FirstOrDefault();
            if (reference == null) reference = _topBarWindows.Values.FirstOrDefault();

            var workArea = MonitorService.WorkingAreaDIP(targetScreen, reference);

            _config.SetAlignModeFor(targetSid, preset.AlignMode);

            int applied = 0, skippedLocked = 0, missing = 0;
            foreach (var entry in preset.Entries)
            {
                var win = _partitionWindows.FirstOrDefault(w => w.Model.Id == entry.Id);
                if (win == null) { missing++; continue; }
                if (win.IsLockedHere) { skippedLocked++; continue; }

                double w = Math.Max(160.0, entry.Width);
                double h = Math.Max(140.0, entry.Height);
                // 预设属于别的屏、或屏幕布局变过时，原坐标可能落在屏外 —— 一律夹回来，
                // 否则「点了应用之后分区不见了」是最容易把人吓到的一类体验。
                double x = Clamp(entry.X, workArea.Left, Math.Max(workArea.Left, workArea.Right - w));
                double y = Clamp(entry.Y, workArea.Top, Math.Max(workArea.Top, workArea.Bottom - h));

                win.ApplyPresetGeometry(x, y, w, h);
                applied++;
            }

            _config.Save();
            RefreshPartitionChrome();
            UpdateAllTopBars();

            var parts = new List<string> { $"已应用预设「{preset.Name}」({applied} 个分区)" };
            if (skippedLocked > 0) parts.Add($"{skippedLocked} 个因锁定跳过");
            if (missing > 0) parts.Add($"{missing} 个分区已不存在");
            ToastWindow.ShowToast(string.Join("，", parts), null, warn: skippedLocked > 0);
        }

        public void DeleteLayoutPreset(string name)
        {
            var presets = _config.GetLayoutPresets();
            int removed = presets.RemoveAll(p => string.Equals(p.Name, name, StringComparison.OrdinalIgnoreCase));
            if (removed == 0) return;

            _config.SetLayoutPresets(presets);
            ToastWindow.ShowToast($"已删除布局预设「{name}」", null, warn: false);
        }

        private static string AlignModeLabel(string? mode) => mode switch
        {
            // ⚠️ 曾经的 "grid"（网格平铺）已下线，与 top 差异极小；
            // 老配置里存着的 grid 由 LayoutEngine 的 default 分支自动回退成 top。
            "left" => "左侧",
            "right" => "右侧",
            _ => "顶部"
        };

        private static double Clamp(double value, double min, double max) =>
            value < min ? min : (value > max ? max : value);

    }
}
