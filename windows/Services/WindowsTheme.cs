using System;
using System.Collections.Generic;

namespace DeskIsle.Services
{
    /// <summary>用户可选的主题模式。</summary>
    public enum WindowsThemeMode
    {
        /// <summary>跟随 Windows 的「应用模式」（注册表 AppsUseLightTheme）。</summary>
        System = 0,

        Light = 1,

        Dark = 2
    }

    /// <summary>解析后的实际主题（System 已经被展开）。</summary>
    public enum WindowsThemeKind
    {
        Light = 0,
        Dark = 1
    }

    /// <summary>
    /// Windows 端专属外观模型 —— 不依赖 WPF，可被 net8.0 测试工程直接链接编译。
    ///
    /// 跨端契约（<see cref="DeskFont"/> / <see cref="PartitionLook"/>）刻意保持不变：
    /// 这里只是「呈现层」的覆盖值，让 Windows 上显示为 Win11 Segoe UI Variable + Fluent 双主题，
    /// 而配置里存下来的颜色 / 字号语义仍是三端共用的那一份。这样 mac 端读同一份配置不会变样。
    /// </summary>
    public static class WindowsTheme
    {
        /// <summary>配置键。Windows 专属，mac 读到多余键会原样透传。</summary>
        public const string SettingKey = "windowsThemeMode";

        public const string SystemValue = "system";
        public const string LightValue = "light";
        public const string DarkValue = "dark";
        public const string DefaultValue = SystemValue;

        /// <summary>
        /// 分区背景不透明度的 Windows 默认值（0–1），是全局滑杆「没有显式存过值」时的唯一来源。
        ///
        /// ⚠️ 为什么不是历史值 0.6：Windows 分区是 <c>AllowsTransparency=True</c> 的分层窗口，
        /// DWM 的 Acrylic/Mica 在这类窗口上并不真正生效（没有系统模糊兜底），卡片背景就是
        /// 唯一遮挡层。0.6 意味着 40% 的桌面直接透出 —— 在国内常见的高饱和亮蓝壁纸下，
        /// 桌面图标、白色文件名会和分区正文叠在一起，完全没法读。
        ///
        /// 取 0.95 的依据：实机在亮蓝壁纸上对比 0.60 / 0.80 / 0.90 / 0.95 / 1.00 五档，
        /// 0.95 已让桌面文件与图标降到「不可辨认的极淡影子」，正文清晰；同时保留 5% 通透
        /// 以维持 Fluent 的层次感（1.0 会退化成死板纯色块）。数值也与本文件
        /// <c>PanelSolidBrush</c> 的 alpha 对齐：深色 #F2≈0.949、浅色 #F5≈0.961。
        ///
        /// 范围约束：必须 ≥ 两套主题 <c>CardBackgroundBrush</c> 的 alpha（深色 #DD≈0.867、
        /// 浅色 #EE≈0.933），否则「分区卡片比顶栏/设置面板还透」，视觉会自相矛盾。
        /// 由 <c>WindowsThemeTests</c> 锁定。
        ///
        /// 注意这是 **Windows 专属默认值**：mac 端 <c>Config.swift</c> 的兜底是 0.10，
        /// 因为它叠在 NSVisualEffectView 系统材质之上，两端渲染模型不同，不要互抄。
        /// 默认值本身不写盘，只有用户主动拖滑杆才会把显式值存进 <c>partitionBgOpacity</c>，
        /// 所以跨端导出配置时不会把这个 Windows 偏好带到 mac。
        /// </summary>
        public const double DefaultPartitionBgOpacity = 0.95;

        /// <summary>非法值一律回退到「跟随系统」，与配置读取的其它布尔/枚举口径一致。</summary>
        public static WindowsThemeMode ParseMode(string? raw)
        {
            if (string.IsNullOrWhiteSpace(raw)) return WindowsThemeMode.System;
            var s = raw.Trim();
            if (string.Equals(s, LightValue, StringComparison.OrdinalIgnoreCase)) return WindowsThemeMode.Light;
            if (string.Equals(s, DarkValue, StringComparison.OrdinalIgnoreCase)) return WindowsThemeMode.Dark;
            return WindowsThemeMode.System;
        }

        public static string ToSettingValue(WindowsThemeMode mode) => mode switch
        {
            WindowsThemeMode.Light => LightValue,
            WindowsThemeMode.Dark => DarkValue,
            _ => SystemValue
        };

        /// <summary>mode 为 System 时用系统「应用模式」决定明暗；否则直接采用用户选择。</summary>
        public static WindowsThemeKind Resolve(WindowsThemeMode mode, bool systemUsesDark)
        {
            if (mode == WindowsThemeMode.Light) return WindowsThemeKind.Light;
            if (mode == WindowsThemeMode.Dark) return WindowsThemeKind.Dark;
            return systemUsesDark ? WindowsThemeKind.Dark : WindowsThemeKind.Light;
        }

        public static bool IsDark(string? modeValue, bool systemUsesDark)
            => Resolve(ParseMode(modeValue), systemUsesDark) == WindowsThemeKind.Dark;

        /// <summary>空 / 未知键一律给黑色，保证 UI 不会因为没有资源而画出白底白字。</summary>
        public static string ColorHex(WindowsThemeKind kind, string key)
            => Palette(kind).TryGetValue(key, out var hex) ? hex : "#FF000000";

        private static readonly IReadOnlyDictionary<string, string> DarkPalette = new Dictionary<string, string>(StringComparer.Ordinal)
        {
            // Fluent 强调色
            ["FluentAccentBrush"] = "#FF0078D4",
            ["FluentAccentHoverBrush"] = "#FF1E90FF",
            ["FluentAccentPressedBrush"] = "#FF005A9E",
            ["AccentSoftBrush"] = "#330078D4",

            // 文字
            ["TextPrimaryBrush"] = "#FFFFFFFF",
            ["TextSecondaryBrush"] = "#FFC8C8C8",
            ["TextTertiaryBrush"] = "#99FFFFFF",
            ["TextDisabledBrush"] = "#FF7A7A7A",
            ["OnAccentBrush"] = "#FFFFFFFF",

            // 卡片 / 容器
            ["CardBackgroundBrush"] = "#DD2B2B2B",
            ["CardBaseBrush"] = "#FF1C1C22",
            ["PanelSolidBrush"] = "#F21C1C22",
            ["PanelBackgroundBrush"] = "#0CFFFFFF",
            ["SubtleFillBrush"] = "#0DFFFFFF",
            ["SubtleHoverFillBrush"] = "#1AFFFFFF",
            ["SubtlePressedFillBrush"] = "#26FFFFFF",
            ["DividerBrush"] = "#20FFFFFF",

            // 输入控件
            ["FieldBackgroundBrush"] = "#15FFFFFF",
            ["FieldBorderBrush"] = "#30FFFFFF",

            // 语义色
            ["DangerBrush"] = "#FFFF6B6B",
            ["DangerSoftBrush"] = "#2EEF4444",
            ["WarningBrush"] = "#FFFFB900",
            ["SuccessBrush"] = "#FF4ADE80",
            ["InfoBrush"] = "#FF64B5F6",
            ["MutedBrush"] = "#FF888888",
            ["WarningSoftBrush"] = "#25FF9800",
            ["SuccessSoftBrush"] = "#254CAF50",
            ["AmberBrush"] = "#FFFFB900",
            ["IdleBrush"] = "#A0FFFFFF",
            ["IdleStrongBrush"] = "#C8FFFFFF",

            // 纯 Color 资源（渐变 / 阴影 / 遮挡层）
            ["CardBorderTopColor"] = "#35FFFFFF",
            ["CardBorderBottomColor"] = "#10FFFFFF",
            ["ShadowColor"] = "#000000",
            // 遮挡层永远是一块「深色玻璃」，不能跟随主题反色（浅色主题下深字压在深底会全瞎）。
            // 下面这组 Gate* 两套主题给同一个值，ThemeManager 换主题时也不会变。
            ["PasscodeOverlayBrush"] = "#F01A1A20",
            ["GateCardBrush"] = "#FF2C2C36",
            ["GateCardBorderBrush"] = "#3CFFFFFF",
            ["GateTextBrush"] = "#FFFFFFFF",
            ["GateSubtleTextBrush"] = "#FFB8B8C4",
            ["GateIconBrush"] = "#FF8FD3F4",
            ["GateFieldBrush"] = "#FF1A1A22",
            ["GateFieldBorderBrush"] = "#70FFFFFF",
            ["GateDotOffBrush"] = "#48FFFFFF",
            ["GateDotOnBrush"] = "#FF60CDFF",
            ["GatePrimaryBtnBrush"] = "#FF0067C0",
            ["GatePrimaryDisabledBtnBrush"] = "#33FFFFFF",
            ["GatePrimaryDisabledTextBrush"] = "#FFA0A0AC",
            ["GateGhostBtnBrush"] = "#1AFFFFFF",
            ["GateGhostBtnBorderBrush"] = "#48FFFFFF",
            ["GateDangerBrush"] = "#FFFF9A94",
            ["TooltipBackgroundBrush"] = "#FF1E1E1E",

            // 历史标题色（仅当分区没有自定义 headerColor 时使用）
            ["HeaderAccentBrush"] = "#FF38BDF8"
        };

        private static readonly IReadOnlyDictionary<string, string> LightPalette = new Dictionary<string, string>(StringComparer.Ordinal)
        {
            ["FluentAccentBrush"] = "#FF0067C0",
            ["FluentAccentHoverBrush"] = "#FF2B7CD4",
            ["FluentAccentPressedBrush"] = "#FF004E95",
            ["AccentSoftBrush"] = "#1A0067C0",

            ["TextPrimaryBrush"] = "#FF1A1A1A",
            ["TextSecondaryBrush"] = "#FF5D5D5D",
            ["TextTertiaryBrush"] = "#80000000",
            ["TextDisabledBrush"] = "#FF9A9A9A",
            ["OnAccentBrush"] = "#FFFFFFFF",

            ["CardBackgroundBrush"] = "#EEF9F9F9",
            ["CardBaseBrush"] = "#FFF9F9F9",
            ["PanelSolidBrush"] = "#F5F9F9F9",
            ["PanelBackgroundBrush"] = "#08000000",
            ["SubtleFillBrush"] = "#08000000",
            ["SubtleHoverFillBrush"] = "#12000000",
            ["SubtlePressedFillBrush"] = "#1C000000",
            ["DividerBrush"] = "#14000000",

            ["FieldBackgroundBrush"] = "#08000000",
            ["FieldBorderBrush"] = "#1A000000",

            ["DangerBrush"] = "#FFC42B1C",
            ["DangerSoftBrush"] = "#1FC42B1C",
            ["WarningBrush"] = "#FF9D6700",
            ["SuccessBrush"] = "#FF107C10",
            ["InfoBrush"] = "#FF0067C0",
            ["MutedBrush"] = "#FF6B6B6B",
            ["WarningSoftBrush"] = "#1FFF9800",
            ["SuccessSoftBrush"] = "#1F4CAF50",
            ["AmberBrush"] = "#FF9D6700",
            ["IdleBrush"] = "#FF8A8A8A",
            ["IdleStrongBrush"] = "#FF5D5D5D",

            ["CardBorderTopColor"] = "#1A000000",
            ["CardBorderBottomColor"] = "#08000000",
            ["ShadowColor"] = "#000000",
            // 遮挡层与当前主题深浅匹配：浅色主题 = 白色磨砂卡片 + 深色文字（不是固定深色玻璃）。
            ["PasscodeOverlayBrush"] = "#F0F9F9F9",
            ["GateCardBrush"] = "#FFFFFFFF",
            ["GateCardBorderBrush"] = "#24000000",
            ["GateTextBrush"] = "#FF1A1A1A",
            ["GateSubtleTextBrush"] = "#FF5D5D5D",
            ["GateIconBrush"] = "#FF0067C0",
            ["GateFieldBrush"] = "#FFFFFFFF",
            ["GateFieldBorderBrush"] = "#FF8A8A8A",
            ["GateDotOffBrush"] = "#FFD0D0D0",
            ["GateDotOnBrush"] = "#FF0067C0",
            ["GatePrimaryBtnBrush"] = "#FF0067C0",
            ["GatePrimaryDisabledBtnBrush"] = "#FFE8E8EC",
            ["GatePrimaryDisabledTextBrush"] = "#FF9A9A9A",
            ["GateGhostBtnBrush"] = "#FFF3F3F5",
            ["GateGhostBtnBorderBrush"] = "#FFC8C8CC",
            ["GateDangerBrush"] = "#FFC42B1C",
            ["TooltipBackgroundBrush"] = "#FFFFFFFF",

            ["HeaderAccentBrush"] = "#FF0067C0"
        };

        public static IReadOnlyDictionary<string, string> Palette(WindowsThemeKind kind)
            => kind == WindowsThemeKind.Dark ? DarkPalette : LightPalette;
    }

    /// <summary>
    /// Win11 字号阶梯（DIP）。与 <see cref="DeskFont"/> 的跨端常量分开：
    /// XAML 用这里的值呈现 Windows 风格，而契约常量原样保留给对拍与 mac 导入。
    /// </summary>
    public static class WinType
    {
        public const double Header = 14;
        public const double Body = 14;
        public const double Secondary = 12;
        public const double Meta = 11;
        public const double Field = 14;
        public const double Icon = 14;
        public const double IconSmall = 12;
        public const double Glyph = 16;
        public const double Badge = 11;
        public const double ModalTitle = 16;
        public const double ModalIcon = 18;
        public const double Gate = 14;
    }
}
