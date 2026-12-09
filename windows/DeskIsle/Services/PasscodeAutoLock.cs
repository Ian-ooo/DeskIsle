using System;

namespace DeskIsle.Services
{
    /// <summary>
    /// 分区密码「自动上锁」的纯判据（与 mac DeskIsleCore/PasscodeAutoLock.swift 同源）。
    ///
    /// - minutes == 0 = 关闭空闲自动锁（系统锁屏 / 睡眠仍立即锁）。
    /// - idleSeconds 取整机最后一次键鼠输入距今秒数（GetLastInputInfo），不是单分区交互。
    /// - 时长只认关闭 / 2 / 3 / 5 四档（默认 2），外部手改的非法值归一为默认值。
    /// </summary>
    public static class PasscodeAutoLock
    {
        public const int DefaultMinutes = 2;
        public static readonly int[] AllowedMinutes = { 0, 2, 3, 5 };

        public static int Normalize(int minutes)
            => Array.IndexOf(AllowedMinutes, minutes) >= 0 ? minutes : DefaultMinutes;

        public static bool ShouldLock(double idleSeconds, int minutes)
        {
            if (minutes <= 0 || double.IsNaN(idleSeconds) || double.IsInfinity(idleSeconds) || idleSeconds < 0)
                return false;
            return idleSeconds >= minutes * 60.0;
        }
    }
}
