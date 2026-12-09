using System;
using System.Runtime.InteropServices;
using System.Security.Principal;

namespace DeskIsle.Services
{
    /// <summary>
    /// 忘记 PIN 后的本机身份确认（Windows 侧，对齐 mac PasscodeAuth）。
    ///
    /// 本机恢复令牌还在时不需要走它；只有令牌丢失（换机 / 换账户 / 凭据被清）才要求
    /// 输入当前 Windows 账户密码。验证只用于允许重设分区 PIN，不保存密码、不写配置。
    /// </summary>
    public static class LocalIdentity
    {
        private const int Logon32LogonInteractive = 2;
        private const int Logon32ProviderDefault = 0;

        [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern bool LogonUser(
            string lpszUsername,
            string lpszDomain,
            string lpszPassword,
            int dwLogonType,
            int dwLogonProvider,
            out IntPtr phToken);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool CloseHandle(IntPtr hObject);

        public static bool VerifyCurrentUser(string password)
        {
            if (string.IsNullOrEmpty(password)) return false;

            string fullName = WindowsIdentity.GetCurrent().Name ?? string.Empty;
            string user = Environment.UserName;
            string domain = Environment.UserDomainName;
            int slash = fullName.IndexOf('\\');
            if (slash > 0)
            {
                domain = fullName.Substring(0, slash);
                user = fullName.Substring(slash + 1);
            }
            else if (!string.IsNullOrWhiteSpace(fullName))
            {
                user = fullName;
            }
            if (string.IsNullOrWhiteSpace(domain)) domain = ".";

            bool ok = LogonUser(user, domain, password,
                                Logon32LogonInteractive, Logon32ProviderDefault, out IntPtr token);
            if (ok && token != IntPtr.Zero) CloseHandle(token);
            return ok;
        }
    }
}
