using System;
using System.Linq;
using System.Security.Cryptography;
using System.Text;

namespace DeskIsle.Services
{
    /// <summary>
    /// 分区 PIN 的加盐 PBKDF2-HMAC-SHA256 纯逻辑（Windows 移植，与 mac DeskIsleCore/PasscodeHash 同源）。
    ///
    /// 这是**隐私遮挡**不是安全加密：PIN 只有 4 位，只挡随手窥屏。
    /// 绝不落明文，只存带盐哈希 <c>v1$iterations$saltHex$hashHex</c>；
    /// UI / 文档一律不出现「加密」「安全保护」字样。
    ///
    /// 常量与口径必须与 mac 及 Python 对拍脚本完全一致，改一处三处同改。
    /// </summary>
    public static class PasscodeHash
    {
        public const string Version = "v1";
        public const int Iterations = 100_000;
        public const int SaltByteCount = 16;
        public const int HashByteCount = 32;
        public const int LockThreshold = 5;

        public static bool IsValidPin(string pin)
            => pin.Length == 4 && pin.All(c => c >= '0' && c <= '9');

        /// <summary>纯 KDF：与 mac <c>derive</c> / Python <c>hashlib.pbkdf2_hmac</c> 逐字节一致。</summary>
        public static byte[] Derive(string pin, byte[] salt, int iterations)
        {
            using var pbkdf2 = new Rfc2898DeriveBytes(
                Encoding.UTF8.GetBytes(pin), salt, iterations, HashAlgorithmName.SHA256);
            return pbkdf2.GetBytes(HashByteCount);
        }

        /// <summary>生成存储串 <c>v1$iterations$saltHex$hashHex</c>。</summary>
        public static string Encode(string pin, byte[] salt, int iterations = Iterations)
        {
            var hash = Derive(pin, salt, iterations);
            return $"{Version}${iterations}${Hex(salt)}${Hex(hash)}";
        }

        /// <summary>恒定时间比较。</summary>
        public static bool Verify(string pin, string stored)
        {
            if (!TryParse(stored, out var it, out var salt, out var hash)) return false;
            var got = Derive(pin, salt, it);
            return CryptographicOperations.FixedTimeEquals(got, hash);
        }

        public static bool TryParse(string s, out int iterations, out byte[] salt, out byte[] hash)
        {
            iterations = 0; salt = Array.Empty<byte>(); hash = Array.Empty<byte>();
            var parts = s.Split('$');
            if (parts.Length != 4 || parts[0] != Version) return false;
            if (!int.TryParse(parts[1], out var it) || it <= 0 || it > 1_000_000) return false;
            if (!TryFromHex(parts[2], out salt) || salt.Length != SaltByteCount) return false;
            if (!TryFromHex(parts[3], out hash) || hash.Length != HashByteCount) return false;
            iterations = it;
            return true;
        }

        /// <summary>连续失败 n 次后的锁定秒数：与前 4 次可试，第 5 次 30s 起翻倍，封顶 3600s。</summary>
        public static int LockSeconds(int failures)
        {
            if (failures < LockThreshold) return 0;
            var s = 30;
            for (var i = 5; i < failures; i++) s = Math.Min(s * 2, 3600);
            return s;
        }

        private static string Hex(byte[] bytes) => string.Concat(bytes.Select(b => b.ToString("x2")));

        private static bool TryFromHex(string s, out byte[] bytes)
        {
            bytes = Array.Empty<byte>();
            if (s.Length % 2 != 0) return false;
            var result = new byte[s.Length / 2];
            for (var i = 0; i < result.Length; i++)
            {
                if (!TryDigit(s[i * 2], out var hi) || !TryDigit(s[i * 2 + 1], out var lo)) return false;
                result[i] = (byte)(hi * 16 + lo);
            }
            bytes = result;
            return true;
        }

        private static bool TryDigit(char c, out int d)
        {
            if (c >= '0' && c <= '9') { d = c - '0'; return true; }
            if (c >= 'a' && c <= 'f') { d = c - 'a' + 10; return true; }
            if (c >= 'A' && c <= 'F') { d = c - 'A' + 10; return true; }
            d = 0; return false;
        }
    }
}
