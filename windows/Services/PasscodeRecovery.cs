using System;
using System.IO;
using System.Security.Cryptography;
using System.Text;

namespace DeskIsle.Services
{
    /// <summary>
    /// 分区 PIN 的**本机恢复令牌**存储（Windows DPAPI / mac Keychain）。
    ///
    /// 用途只有一个：用户忘 PIN 时用它确认本机账户身份，然后重设 PIN。
    /// - DPAPI `CurrentUser` scope：只有当前 Windows 账户能解，换账户 / 换机解不开。
    /// - 只存本地文件，**不写配置、不跨端同步** —— 恢复本来就是本机账户级操作。
    /// - 设置密码时写入，改密码时覆盖，移除密码时删除。
    /// </summary>
    public static class PasscodeRecovery
    {
        private static string DirPath => System.IO.Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "DeskIsle", "passcode");

        private static string FilePath(string partitionID)
            => System.IO.Path.Combine(DirPath, SafeName(partitionID) + ".bin");

        // DPAPI entropy：让本 app 的密文与其他 app 的隔离（scope 已是 CurrentUser，这层锦上添花）。
        private static readonly byte[] Entropy = Encoding.UTF8.GetBytes("deskisle.partition.pin.v1");

        private static string SafeName(string id)
        {
            var sb = new StringBuilder();
            foreach (var c in id)
                sb.Append(char.IsLetterOrDigit(c) || c == '-' || c == '_' ? c : '_');
            return sb.ToString();
        }

        public static void Store(string pin, string partitionID)
        {
            try
            {
                Directory.CreateDirectory(DirPath);
                var cipher = ProtectedData.Protect(Encoding.UTF8.GetBytes(pin), Entropy,
                                                   DataProtectionScope.CurrentUser);
                File.WriteAllBytes(FilePath(partitionID), cipher);
            }
            catch { /* 恢复令牌写失败不影响主功能（密码哈希已在配置里） */ }
        }

        public static string? Load(string partitionID)
        {
            try
            {
                var path = FilePath(partitionID);
                if (!File.Exists(path)) return null;
                var plain = ProtectedData.Unprotect(File.ReadAllBytes(path), Entropy,
                                                    DataProtectionScope.CurrentUser);
                return Encoding.UTF8.GetString(plain);
            }
            catch { return null; }
        }

        public static void Remove(string partitionID)
        {
            try
            {
                var path = FilePath(partitionID);
                if (File.Exists(path)) File.Delete(path);
            }
            catch { }
        }
    }
}
