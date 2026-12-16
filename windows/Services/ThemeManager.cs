using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Windows;
using System.Windows.Media;
using Microsoft.Win32;

namespace DeskIsle.Services
{
    /// <summary>
    /// Windows 专属皮肤层：把 <see cref="WindowsTheme"/> 的纯色表注入 Application.Resources，
    /// 并提供一个「跟随主题自动变色」的笔刷给代码后台使用。
    ///
    /// XAML 侧全部用 {DynamicResource …}，所以切换主题时现有窗口立即换色；
    /// 代码后台用 <see cref="Brush(string)"/> 拿到的也是随主题变色的共享笔刷。
    /// 不修改 <see cref="DeskFont"/> / <see cref="PartitionLook"/> 的跨端契约常量。
    /// </summary>
    public static class ThemeManager
    {
        private const string MarkerKey = "__DeskIsleWindowsTheme";

        private static readonly Dictionary<string, SolidColorBrush> LiveBrushes =
            new(StringComparer.Ordinal);

        /// <summary>首次调用即使解析结果与默认值相同也要注入资源字典。</summary>
        private static bool _applied;

        public static WindowsThemeKind CurrentKind { get; private set; } = WindowsThemeKind.Dark;
        public static WindowsThemeMode CurrentMode { get; private set; } = WindowsThemeMode.System;

        /// <summary>主题真正发生变化时触发（App 借此刷新分区背景等代码后台状态）。</summary>
        public static event Action? Changed;

        /// <summary>读取 Windows「应用模式」：AppsUseLightTheme=0 表示深色。</summary>
        public static bool SystemUsesDark()
        {
            try
            {
                using var key = Registry.CurrentUser.OpenSubKey(
                    @"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
                if (key?.GetValue("AppsUseLightTheme") is int v) return v == 0;
            }
            catch
            {
                // 注册表不可读时按浅色处理：Win10/11 默认浅色，至少不会白底白字。
            }
            return false;
        }

        /// <summary>按配置模式 + 当前系统模式解析并应用主题。返回是否真的换了主题。</summary>
        public static bool ApplyFromMode(string? modeValue)
        {
            var mode = WindowsTheme.ParseMode(modeValue);
            var kind = WindowsTheme.Resolve(mode, SystemUsesDark());
            bool modeChanged = mode != CurrentMode;
            bool kindChanged = kind != CurrentKind;

            CurrentMode = mode;
            if (_applied && !kindChanged && !modeChanged) return false;

            _applied = true;
            CurrentKind = kind;
            ApplyResources(kind);
            Changed?.Invoke();
            return true;
        }

        /// <summary>系统模式可能变了但用户设置没变：重新解析一次。</summary>
        public static bool RefreshFromSystem() => ApplyFromMode(WindowsTheme.ToSettingValue(CurrentMode));

        private static void ApplyResources(WindowsThemeKind kind)
        {
            var app = Application.Current;
            if (app == null) return;

            var palette = WindowsTheme.Palette(kind);
            var merged = app.Resources.MergedDictionaries;
            var dict = merged.FirstOrDefault(d => d.Contains(MarkerKey));
            if (dict == null)
            {
                dict = new ResourceDictionary();
                merged.Insert(0, dict);
            }
            dict.Clear();
            dict[MarkerKey] = true;

            foreach (var pair in palette)
            {
                var color = ParseHex(pair.Value);
                if (pair.Key.EndsWith("Color", StringComparison.Ordinal))
                    dict[pair.Key] = color;
                else
                    dict[pair.Key] = new SolidColorBrush(color);
            }

            // 代码后台创建的笔刷不是 DynamicResource，只能在这里统一改色。
            foreach (var pair in LiveBrushes)
            {
                if (palette.TryGetValue(pair.Key, out var hex))
                    pair.Value.Color = ParseHex(hex);
            }
        }

        /// <summary>随主题自动变色的共享笔刷。不要 Freeze（Freeze 后就收不到换色）。</summary>
        public static Brush Brush(string key)
        {
            if (LiveBrushes.TryGetValue(key, out var brush)) return brush;
            brush = new SolidColorBrush(ParseHex(WindowsTheme.ColorHex(CurrentKind, key)));
            LiveBrushes[key] = brush;
            return brush;
        }

        public static Color Color(string key) => ParseHex(WindowsTheme.ColorHex(CurrentKind, key));

        internal static Color ParseHex(string hex)
        {
            var s = (hex ?? string.Empty).Trim().TrimStart('#');
            if (s.Length == 6) s = "FF" + s;
            if (s.Length != 8) return System.Windows.Media.Colors.Black;
            try
            {
                return System.Windows.Media.Color.FromArgb(
                    byte.Parse(s.Substring(0, 2), NumberStyles.HexNumber, CultureInfo.InvariantCulture),
                    byte.Parse(s.Substring(2, 2), NumberStyles.HexNumber, CultureInfo.InvariantCulture),
                    byte.Parse(s.Substring(4, 2), NumberStyles.HexNumber, CultureInfo.InvariantCulture),
                    byte.Parse(s.Substring(6, 2), NumberStyles.HexNumber, CultureInfo.InvariantCulture));
            }
            catch
            {
                return System.Windows.Media.Colors.Black;
            }
        }
    }
}
