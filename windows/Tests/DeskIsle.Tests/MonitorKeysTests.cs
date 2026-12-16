using DeskIsle.Services;
using Xunit;

namespace DeskIsle.Tests
{
    /// <summary>
    /// 显示器稳定键的纯逻辑（<see cref="MonitorKeys"/>）。
    ///
    /// 背景：屏归属曾用 DeviceName（\\.\DISPLAY1），它是**每次开机重排**的运行时编号，
    /// 分区重启后会换屏/被自愈改挂主屏 —— mac 端同一根因已用稳定键根治（commit d80a06e）。
    /// 这组用例锁住键格式的两条约定：UID 段必须剥掉（会话内才有的尾巴）、
    /// 拿不到 EDID 时退回 dev: 兜底而不是崩。
    /// </summary>
    public class MonitorKeysTests
    {
        [Theory]
        [InlineData(@"MONITOR\GSM5B09\5&10a58c96&0&UID4402",
                    @"MONITOR\GSM5B09\5&10a58c96&0")]
        [InlineData(@"MONITOR\DELA0D2\1&abcdef12&0&UID256",
                    @"MONITOR\DELA0D2\1&abcdef12&0")]
        // 小写 uid 也要认（驱动实现不一）
        [InlineData(@"MONITOR\GSM5B09\5&10a58c96&0&uid4402",
                    @"MONITOR\GSM5B09\5&10a58c96&0")]
        public void Normalize_StripsTrailingUid(string raw, string expected)
        {
            Assert.Equal(expected, MonitorKeys.NormalizeEdidDeviceId(raw));
        }

        [Theory]
        [InlineData(@"MONITOR\GSM5B09\5&10a58c96&0")]
        [InlineData(@"MONITOR\GSM5B09")]
        public void Normalize_KeepsDeviceIdWithoutUid(string raw)
        {
            Assert.Equal(raw, MonitorKeys.NormalizeEdidDeviceId(raw));
        }

        [Fact]
        public void StableKey_UsesEdidPrefixForRealMonitor()
        {
            var key = MonitorKeys.StableKey(@"MONITOR\GSM5B09\5&10a58c96&0&UID4402", @"\\.\DISPLAY1");
            Assert.Equal(@"edid:MONITOR\GSM5B09\5&10a58c96&0", key);
        }

        [Fact]
        public void StableKey_FallsBackToDevicePrefixWhenNoEdid()
        {
            // 虚拟屏 / 无线投屏拿不到 DeviceID → 兜底（不稳定，但与旧行为等价）
            var key = MonitorKeys.StableKey(null, @"\\.\DISPLAY2");
            Assert.Equal(@"dev:\\.\DISPLAY2", key);

            var key2 = MonitorKeys.StableKey("", @"\\.\DISPLAY3");
            Assert.Equal(@"dev:\\.\DISPLAY3", key2);
        }

        [Fact]
        public void StableKey_MacKeysNeverCollideWithWindowsPrefixes()
        {
            // mac 写的 uuid: 键在本端不匹配任何前缀分支 —— 归属解析应视为「找不到屏」
            // 走寄放，而不是把它误当 dev: 兜底解析。前缀互异是这条保障的基础。
            Assert.DoesNotContain(MonitorKeys.DevicePrefix, "uuid:A723F257-1234");
            Assert.StartsWith(MonitorKeys.EdidPrefix,
                MonitorKeys.StableKey(@"MONITOR\GSM5B09\5&10a58c96&0&UID4402", @"\\.\DISPLAY1"));
        }
    }
}
