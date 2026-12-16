using System;
using System.Linq;
using DeskIsle.Services;
using Xunit;

namespace DeskIsle.Tests
{
    /// <summary>
    /// Windows 专属皮肤层的纯逻辑断言。刻意不碰 WPF，保持测试工程 net8.0 可跨平台运行。
    /// </summary>
    public class WindowsThemeTests
    {
        [Theory]
        [InlineData(null, WindowsThemeMode.System)]
        [InlineData("", WindowsThemeMode.System)]
        [InlineData("SYSTEM", WindowsThemeMode.System)]
        [InlineData("unknown", WindowsThemeMode.System)]
        [InlineData("light", WindowsThemeMode.Light)]
        [InlineData(" Dark ", WindowsThemeMode.Dark)]
        public void ParseMode_归一化(string? raw, WindowsThemeMode expected)
            => Assert.Equal(expected, WindowsTheme.ParseMode(raw));

        [Theory]
        [InlineData(WindowsThemeMode.System, true, WindowsThemeKind.Dark)]
        [InlineData(WindowsThemeMode.System, false, WindowsThemeKind.Light)]
        [InlineData(WindowsThemeMode.Light, true, WindowsThemeKind.Light)]
        [InlineData(WindowsThemeMode.Dark, false, WindowsThemeKind.Dark)]
        public void Resolve_显式选择优先于系统(WindowsThemeMode mode, bool systemDark, WindowsThemeKind expected)
            => Assert.Equal(expected, WindowsTheme.Resolve(mode, systemDark));

        [Fact]
        public void 模式往返_只写规范值()
        {
            foreach (WindowsThemeMode mode in Enum.GetValues(typeof(WindowsThemeMode)))
            {
                var value = WindowsTheme.ToSettingValue(mode);
                Assert.Equal(mode, WindowsTheme.ParseMode(value));
                Assert.Equal(value, value.Trim().ToLowerInvariant());
            }
        }

        [Fact]
        public void 两套主题资源键完全对齐()
        {
            var dark = WindowsTheme.Palette(WindowsThemeKind.Dark);
            var light = WindowsTheme.Palette(WindowsThemeKind.Light);
            Assert.NotEmpty(dark);
            Assert.Equal(dark.Keys.OrderBy(k => k), light.Keys.OrderBy(k => k));
        }

        [Fact]
        public void 所有色值都是合法WPF十六进制()
        {
            foreach (var kind in new[] { WindowsThemeKind.Light, WindowsThemeKind.Dark })
            {
                foreach (var pair in WindowsTheme.Palette(kind))
                {
                    var s = pair.Value;
                    Assert.StartsWith("#", s);
                    Assert.True(s.Length == 7 || s.Length == 9, $"{kind}/{pair.Key}={s}");
                    Assert.All(s.Skip(1), c => Assert.Contains(c, "0123456789ABCDEFabcdef"));
                }
            }
        }

        [Fact]
        public void 深浅主题的文字与卡片背景有足够对比()
        {
            // 防止回归成「浅色主题白底白字」：主文字亮度必须明显低于卡片底色。
            int Luminance(string hex)
            {
                var s = hex.TrimStart('#');
                if (s.Length == 8) s = s.Substring(2);
                int r = Convert.ToInt32(s.Substring(0, 2), 16);
                int g = Convert.ToInt32(s.Substring(2, 2), 16);
                int b = Convert.ToInt32(s.Substring(4, 2), 16);
                return r * 299 / 1000 + g * 587 / 1000 + b * 114 / 1000;
            }

            var light = WindowsTheme.Palette(WindowsThemeKind.Light);
            Assert.True(Luminance(light["TextPrimaryBrush"]) < 80);
            Assert.True(Luminance(light["CardBaseBrush"]) > 220);

            var dark = WindowsTheme.Palette(WindowsThemeKind.Dark);
            Assert.True(Luminance(dark["TextPrimaryBrush"]) > 220);
            Assert.True(Luminance(dark["CardBaseBrush"]) < 80);
        }

        [Fact]
        public void Windows字号阶梯比mac契约常量更接近Win11标准()
        {
            Assert.Equal(14, WinType.Header);
            Assert.Equal(14, WinType.Body);
            Assert.Equal(12, WinType.Secondary);
            Assert.True(WinType.Header > DeskFont.Header);
            Assert.True(WinType.Body > AppType.RowTitle);
            // 契约常量不能被皮肤层顺手改掉：跨端对拍依赖它们。
            Assert.Equal(12.5, DeskFont.Header);
            Assert.Equal(13, AppType.RowTitle);
        }

        [Fact]
        public void 分区背景默认不透明度_足以遮住亮色壁纸且保留层次()
        {
            double v = WindowsTheme.DefaultPartitionBgOpacity;
            // 必须是合法透明度，且不能退回历史值 0.6（蓝色壁纸下桌面图标/文件名会透进正文）。
            Assert.InRange(v, 0.0, 1.0);
            Assert.True(v >= 0.9, "低于 0.9 时高饱和亮蓝壁纸仍会透出可辨认的桌面文件");
            // 也不能拉满成死板纯色块 —— 保留一点通透维持 Fluent 层次。
            Assert.True(v < 1.0);
            // 滑杆是整数百分比，默认值换算后应当正好是整数，避免 UI 显示与实值错位。
            Assert.Equal(v * 100, Math.Round(v * 100));
        }

        [Fact]
        public void 分区背景默认不透明度_不低于两套主题卡片自身的alpha()
        {
            // ApplyCardBackground 用滑杆 alpha 覆盖 CardBorder.Background 的
            // DynamicResource CardBackgroundBrush。若默认值反而低于色板自带的 alpha，
            // 就会出现「分区卡片比顶栏/设置面板还透」的自相矛盾观感。
            double v = WindowsTheme.DefaultPartitionBgOpacity;
            foreach (WindowsThemeKind kind in Enum.GetValues(typeof(WindowsThemeKind)))
            {
                string hex = WindowsTheme.Palette(kind)["CardBackgroundBrush"];
                string s = hex.TrimStart('#');
                Assert.Equal(8, s.Length);   // AARRGGBB
                double themeAlpha = Convert.ToInt32(s.Substring(0, 2), 16) / 255.0;
                Assert.True(v >= themeAlpha,
                    $"{kind} 卡片色板 alpha={themeAlpha:F3} 高于默认滑杆 {v:F3}");
            }
        }

        [Fact]
        public void 分区背景默认不透明度_与实心面板alpha对齐()
        {
            // 0.95*255≈242=0xF2，应当与 PanelSolidBrush（深色 #F2 / 浅色 #F5）同档。
            double v = WindowsTheme.DefaultPartitionBgOpacity;
            foreach (WindowsThemeKind kind in Enum.GetValues(typeof(WindowsThemeKind)))
            {
                string s = WindowsTheme.Palette(kind)["PanelSolidBrush"].TrimStart('#');
                double solidAlpha = Convert.ToInt32(s.Substring(0, 2), 16) / 255.0;
                Assert.InRange(Math.Abs(v - solidAlpha), 0.0, 0.02);
            }
        }
    }
}
