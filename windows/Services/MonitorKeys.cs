using System;

namespace DeskIsle.Services
{
    /// <summary>
    /// 显示器**稳定键**的纯逻辑（跨端约定的唯一实现处）。
    ///
    /// 与 mac <c>DeskIsleCore</c>/<c>ScreenIdentity</c> 同源的设计：
    /// 配置里的 <c>screenKey</c> 用「前缀 + 硬件派生串」表达可靠度 ——
    /// - mac： <c>uuid:…</c>（EDID UUID 派生）/ <c>dev:…</c>（运行时 ID 兜底）；
    /// - 本端：<c>edid:…</c>（EDID DeviceID 派生）/ <c>dev:…</c>（DeviceName 兜底）。
    /// 两端前缀不同（uuid:/edid:）互不误认：读到对方的键解析不到屏，走「暂时寄放」而不是乱归。
    ///
    /// 纯字符串运算、不碰任何 Windows API —— 这是为了能进
    /// <c>DeskIsle.Tests</c>（net8.0，非 Windows 可跑）。
    /// </summary>
    public static class MonitorKeys
    {
        /// <summary>硬件派生键前缀（本端 = EDID DeviceID）。</summary>
        public const string EdidPrefix = "edid:";

        /// <summary>兜底键前缀：不稳定，仅用于「没有更好选择」时避免崩溃。</summary>
        public const string DevicePrefix = "dev:";

        /// <summary>
        /// 由监视器 EDID DeviceID（如 <c>MONITOR\GSM5B09\5&amp;10a58c96&amp;0&amp;UID4402</c>）
        /// 构造稳定键；拿不到 DeviceID（虚拟屏 / 无线投屏）时退回 <c>dev:&lt;DeviceName&gt;</c>。
        /// </summary>
        public static string StableKey(string? edidDeviceId, string deviceName)
        {
            if (string.IsNullOrEmpty(edidDeviceId)) return DevicePrefix + deviceName;
            return EdidPrefix + NormalizeEdidDeviceId(edidDeviceId);
        }

        /// <summary>
        /// 归一化 EDID DeviceID：去掉尾部的 <c>&amp;UID&lt;数字&gt;</c>（会话内唯一 ID，重启会变）。
        /// 留下 <c>MONITOR\GSM5B09\5&amp;10a58c96&amp;0</c> —— 厂商/型号/连接实例，同接口跨重启稳定。
        /// 没有 UID 段的原样返回。
        /// </summary>
        public static string NormalizeEdidDeviceId(string deviceId)
        {
            int idx = deviceId.LastIndexOf("&UID", StringComparison.OrdinalIgnoreCase);
            return idx > 0 ? deviceId.Substring(0, idx) : deviceId;
        }
    }
}
