using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

namespace DeskIsle.Services
{
    /// <summary>
    /// 分区 PIN 的**会话内**锁定状态（内存态，绝不落盘）。对齐 mac PasscodeState。
    ///
    /// - 「当前是否锁定」不写配置：每次启动所有设了密码的分区都重新锁定。
    /// - 失败计数 / 锁定截止时间只在内存：重启清零。
    /// - 解锁态变化通过 <see cref="Changed"/> 事件驱动各 PartitionWindow 刷新遮挡层。
    /// </summary>
    public sealed class PasscodeState
    {
        public static readonly PasscodeState Instance = new();

        private readonly HashSet<string> _unlocked = new(StringComparer.Ordinal);
        private readonly Dictionary<string, int> _failures = new(StringComparer.Ordinal);
        private readonly Dictionary<string, DateTime> _lockUntil = new(StringComparer.Ordinal);

        /// <summary>任一分区解锁态变化（参数 = 分区 id）。UI 订阅它刷新遮挡。</summary>
        public event Action<string>? Changed;

        /// <summary>空闲自动锁分钟数来源，由 App 从配置注入（0 = 关闭）。</summary>
        public Func<int> AutoLockMinutesProvider { get; set; } = () => PasscodeAutoLock.DefaultMinutes;

        [StructLayout(LayoutKind.Sequential)]
        private struct LASTINPUTINFO
        {
            public uint cbSize;
            public uint dwTime;
        }

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool GetLastInputInfo(ref LASTINPUTINFO plii);

        /// <summary>
        /// 整机最后一次键鼠输入距今秒数。用 GetTickCount 同口径的无符号回绕值相减，
        /// 避免系统运行超过 24.8 天后 Environment.TickCount 变负数导致差值为负。
        /// </summary>
        private static double IdleSeconds()
        {
            var info = new LASTINPUTINFO { cbSize = (uint)Marshal.SizeOf(typeof(LASTINPUTINFO)) };
            if (!GetLastInputInfo(ref info)) return 0;   // 查询失败宁可不自动锁
            uint now = unchecked((uint)Environment.TickCount);
            return unchecked(now - info.dwTime) / 1000.0;
        }

        /// <summary>由 App 的秒级 DispatcherTimer 调用：空闲超阈值就重新遮挡。</summary>
        public void Tick()
        {
            if (_unlocked.Count == 0) return;
            if (!PasscodeAutoLock.ShouldLock(IdleSeconds(), AutoLockMinutesProvider())) return;
            LockAll();
        }

        /// <summary>系统锁屏 / 睡眠：无条件重新遮挡所有已解锁分区。</summary>
        public void LockAll()
        {
            if (_unlocked.Count == 0) return;
            var affected = new List<string>(_unlocked);
            _unlocked.Clear();
            _failures.Clear();
            _lockUntil.Clear();
            foreach (var id in affected) Changed?.Invoke(id);
        }

        public bool IsProtected(Models.PartitionModel model)
            => !string.IsNullOrEmpty(model.PasscodeHash)
               && PasscodeHash.TryParse(model.PasscodeHash, out _, out _, out _);

        public bool IsLocked(string id, Models.PartitionModel model)
            => IsProtected(model) && !_unlocked.Contains(id);

        public enum VerifyResult { Ok, WrongPin, Locked, NoPassword }

        /// <summary>校验 PIN。成功解锁并清失败态；失败按 PasscodeHash.LockSeconds 递增锁定。</summary>
        public VerifyResult Verify(string pin, string id, Models.PartitionModel model, out int remainingSeconds)
        {
            remainingSeconds = 0;
            if (string.IsNullOrEmpty(model.PasscodeHash)
                || !PasscodeHash.TryParse(model.PasscodeHash, out _, out _, out _))
                return VerifyResult.NoPassword;

            if (_lockUntil.TryGetValue(id, out var until) && DateTime.Now < until)
            {
                remainingSeconds = Math.Max(1, (int)Math.Ceiling((until - DateTime.Now).TotalSeconds));
                return VerifyResult.Locked;
            }

            if (!PasscodeHash.IsValidPin(pin) || !PasscodeHash.Verify(pin, model.PasscodeHash))
            {
                var n = _failures.TryGetValue(id, out var prev) ? prev + 1 : 1;
                _failures[id] = n;
                var secs = PasscodeHash.LockSeconds(n);
                if (secs > 0) _lockUntil[id] = DateTime.Now.AddSeconds(secs);
                return VerifyResult.WrongPin;
            }

            _unlocked.Add(id);
            _failures.Remove(id);
            _lockUntil.Remove(id);
            Changed?.Invoke(id);
            return VerifyResult.Ok;
        }

        /// <summary>剩余锁定秒数（0 = 未被锁定）。</summary>
        public int LockedSeconds(string id)
        {
            if (_lockUntil.TryGetValue(id, out var until) && DateTime.Now < until)
                return Math.Max(1, (int)Math.Ceiling((until - DateTime.Now).TotalSeconds));
            return 0;
        }

        /// <summary>手动上锁：丢掉本会话解锁态，内容立即重新遮挡（与 mac lock(id:) 同口径）。</summary>
        public void Lock(string id)
        {
            _unlocked.Remove(id);
            _failures.Remove(id);
            _lockUntil.Remove(id);
            Changed?.Invoke(id);
        }

        /// <summary>设置 / 改密码成功后调用：立即重新遮挡（与 mac lockAfterSet 同口径）。</summary>
        public void LockAfterSet(string id) => Lock(id);

        public void Forget(string id)
        {
            _unlocked.Remove(id);
            _failures.Remove(id);
            _lockUntil.Remove(id);
            Changed?.Invoke(id);
        }
    }
}
