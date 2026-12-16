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
        // MARK: - 托盘

        private void InitSystemTray()
        {
            _notifyIcon = new NotifyIcon
            {
                Text = "DeskIsle 桌岛",
                Visible = true,
                Icon = LoadAppIcon()
            };

            _trayMenu = new ContextMenuStrip();
            // 菜单每次打开都刷新勾选态：锁定可以在多处改变（托盘、分区设置），
            // 而且它是**按屏**的 —— 光标移到另一块屏后，同一个菜单项的含义就变了。
            _trayMenu.Opening += (_, _) => SyncTrayMenuState();
            BuildTrayMenu();
            _notifyIcon.ContextMenuStrip = _trayMenu;
            _notifyIcon.DoubleClick += (_, _) => ToggleGhostMode();
        }

        private static Icon LoadAppIcon()
        {
            string iconPath = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "Resources", "app.ico");
            try
            {
                if (File.Exists(iconPath)) return new Icon(iconPath);
            }
            catch
            {
                // 图标读取失败不该阻止程序启动
            }
            return SystemIcons.Application;
        }

        /// <summary>
        /// 托盘菜单每次打开前的状态同步。
        /// 锁定项打勾与否取决于**光标所在屏**（多屏独立），所以只能在打开那一刻算 ——
        /// 构建菜单时算一次是不够的：用户换个屏再点开，同一个菜单项该反映另一块屏。
        /// </summary>
        private void SyncTrayMenuState()
        {
            if (_lockMenuItem == null) return;
            var screen = MonitorService.ScreenUnderCursor();
            _lockMenuItem.Checked = _config.IsScreenLocked(MonitorService.DeviceIdOf(screen));
            if (_showAllMenuItem != null)
                _showAllMenuItem.Enabled = _config.HiddenPartitionCount > 0;
            RefreshThemeMenuChecks();
        }

        private void RefreshThemeMenuChecks()
        {
            if (_themeModeItems.Count == 0) return;
            string current = _config.ThemeMode;
            foreach (var kv in _themeModeItems)
                kv.Value.Checked = string.Equals(kv.Key, current, StringComparison.OrdinalIgnoreCase);
        }

        /// <summary>重建托盘菜单。新增托盘项时**只改这一处**，不必到处找菜单定义。</summary>
        private void BuildTrayMenu()
        {
            if (_trayMenu == null) return;
            _trayMenu.Items.Clear();

            _trayMenu.Items.Add(new ToolStripMenuItem("🏝️ DeskIsle 桌岛") { Enabled = false });
            _trayMenu.Items.Add(new ToolStripSeparator());

            _trayMenu.Items.Add(new ToolStripMenuItem("➕ 新建分区...", null, (_, _) => OpenNewPartitionDialog()));

            // 全局搜索：托盘入口 + 显示当前快捷键（真正注册走 RegisterHotKey，
            // 这里只是把组合显示出来，让用户知道有这个东西可点）
            _searchMenuItem = new ToolStripMenuItem("🔍 全局搜索...", null, (_, _) => OpenGlobalSearch())
            {
                ShortcutKeyDisplayString = _config.SearchHotkey
            };
            _trayMenu.Items.Add(_searchMenuItem);

            _trayMenu.Items.Add(new ToolStripSeparator());

            // 显隐只作用于「光标所在显示器」上的分区（多屏下每屏独立控制）
            _trayMenu.Items.Add(new ToolStripMenuItem("👁️ 显示/隐藏本屏分区", null, (_, _) => ToggleGhostMode()));

            // 单分区「关闭」的恢复入口：没有它，用户关掉一个分区就再也找不回来。
            _showAllMenuItem = new ToolStripMenuItem("👁️ 显示所有分区", null, (_, _) => ShowAllPartitions());
            _trayMenu.Items.Add(_showAllMenuItem);

            // 锁定是**状态型**开关 ⇒ 打勾，且用 CheckOnClick=false：勾选态由配置决定，
            // 不能让 WinForms 自己翻（它不知道「按屏」这回事，光标换块屏就对不上了）。
            _lockMenuItem = new ToolStripMenuItem("🔒 锁定本屏分区位置", null, (_, _) => ToggleScreenLock())
            {
                CheckOnClick = false
            };
            _trayMenu.Items.Add(_lockMenuItem);

            var alignMenu = new ToolStripMenuItem("📐 分区排版对齐");
            _alignModeItems.Clear();
            foreach (var (mode, label) in new[]
                     {
                         ("top", "顶部横向排序"), ("left", "左侧纵向对齐"),
                         ("right", "右侧纵向对齐")
                     })
            {
                var m = mode;
                var mi = new ToolStripMenuItem(label, null, (_, _) => AlignPartitions(m));
                _alignModeItems[m] = mi;
                alignMenu.DropDownItems.Add(mi);
            }
            alignMenu.DropDownOpening += (_, _) => RefreshAlignMenuChecks();
            alignMenu.DropDownItems.Add(new ToolStripSeparator());
            // 执行型两项：点后正常收起菜单
            alignMenu.DropDownItems.Add(new ToolStripMenuItem("重新对齐分区", null, (_, _) => RealignPartitions()));
            alignMenu.DropDownItems.Add(new ToolStripMenuItem("所有分区自适应高度", null, (_, _) => AutoFitAllPartitions()));
            _trayMenu.Items.Add(alignMenu);

            // 布局预设：内容随配置变化，每次下拉时重建（见 RefreshPresetMenu）
            _presetMenu = new ToolStripMenuItem("🗂️ 布局预设");
            _presetMenu.DropDownOpening += (_, _) => RefreshPresetMenu();
            RefreshPresetMenu();
            _trayMenu.Items.Add(_presetMenu);

            _trayMenu.Items.Add(new ToolStripSeparator());
            _trayMenu.Items.Add(new ToolStripMenuItem("🧭 显示顶部导航栏", null, (_, _) => ToggleTopBarVisibility()));

            var themeMenu = new ToolStripMenuItem("🎨 界面主题");
            _themeModeItems.Clear();
            foreach (var (value, label) in new[]
                     {
                         (WindowsTheme.SystemValue, "跟随系统"),
                         (WindowsTheme.LightValue, "浅色"),
                         (WindowsTheme.DarkValue, "深色")
                     })
            {
                var v = value;
                var mi = new ToolStripMenuItem(label, null, (_, _) => SetThemeMode(v)) { CheckOnClick = false };
                _themeModeItems[v] = mi;
                themeMenu.DropDownItems.Add(mi);
            }
            themeMenu.DropDownOpening += (_, _) => RefreshThemeMenuChecks();
            _trayMenu.Items.Add(themeMenu);

            _trayMenu.Items.Add(new ToolStripSeparator());
            _trayMenu.Items.Add(new ToolStripMenuItem("⚙️ 全局设置与备份...", null, (_, _) => OpenSettingsDialog()));
            _trayMenu.Items.Add(new ToolStripSeparator());
            _trayMenu.Items.Add(new ToolStripMenuItem("⏻ 退出 DeskIsle", null, (_, _) => QuitApp()));
        }

        /// <summary>
        /// 重建「布局预设」子菜单。
        /// 在每次下拉时重建，而不是在保存/删除后手动刷新 —— 前者只有一处代码，
        /// 不会出现「在设置面板里加了预设、托盘里却没有」这种不一致。
        /// </summary>
        private void RefreshPresetMenu()
        {
            if (_presetMenu == null) return;
            _presetMenu.DropDownItems.Clear();

            var presets = _config.GetLayoutPresets();
            var cursorScreen = MonitorService.DeviceIdOf(MonitorService.ScreenUnderCursor());

            if (presets.Count == 0)
            {
                _presetMenu.DropDownItems.Add(new ToolStripMenuItem("（尚无预设）") { Enabled = false });
            }
            else
            {
                foreach (var preset in presets)
                {
                    var captured = preset;
                    bool sameScreen = captured.ScreenId == cursorScreen;
                    var item = new ToolStripMenuItem($"应用：{captured.Name}", null, (_, _) => ApplyLayoutPreset(captured));
                    item.ToolTipText = sameScreen
                        ? $"恢复到保存时的位置与尺寸（{captured.Entries.Count} 个分区）"
                        : "该预设属于另一块显示器，应用后会夹回本屏可视范围";
                    _presetMenu.DropDownItems.Add(item);
                }
            }

            _presetMenu.DropDownItems.Add(new ToolStripSeparator());
            _presetMenu.DropDownItems.Add(new ToolStripMenuItem("💾 保存当前布局为预设...", null, (_, _) => SaveLayoutPresetInteractive()));

            if (presets.Count > 0)
            {
                var deleteMenu = new ToolStripMenuItem("🗑️ 删除预设");
                foreach (var preset in presets)
                {
                    var captured = preset;
                    deleteMenu.DropDownItems.Add(new ToolStripMenuItem(captured.Name, null, (_, _) => DeleteLayoutPreset(captured.Name)));
                }
                _presetMenu.DropDownItems.Add(deleteMenu);
            }
        }

        private void UpdateSearchShortcutDisplay()
        {
            if (_searchMenuItem != null) _searchMenuItem.ShortcutKeyDisplayString = _config.SearchHotkey;
        }

        /// <summary>
        /// 给三个对齐模式项打 ✓（与 mac 托盘一致：当前模式那一项显示勾选）。
        /// 勾的是**光标所在屏**的模式 —— 每屏各自一套，多屏下光看勾也能知道这块屏用的哪种。
        /// </summary>
        private void RefreshAlignMenuChecks()
        {
            if (_alignModeItems.Count == 0) return;
            var sid = MonitorService.DeviceIdOf(MonitorService.ScreenUnderCursor());
            var cur = _config.AlignModeFor(sid);
            foreach (var kv in _alignModeItems)
            {
                kv.Value.Checked = string.Equals(kv.Key, cur, StringComparison.OrdinalIgnoreCase);
            }
        }

    }
}
