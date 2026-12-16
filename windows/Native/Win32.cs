using System;
using System.IO;
using System.Runtime.InteropServices;
using DeskIsle.Services;

namespace DeskIsle.Native
{
    public static class Win32
    {
        // Window Messages
        public const int WM_ACTIVATE = 0x0006;
        public const int WA_INACTIVE = 0;
        public const int WM_NCHITTEST = 0x0084;
        public const int WM_NCLBUTTONDBLCLK = 0x00A3;
        public const int WM_HOTKEY = 0x0312;
        public const int WM_MOUSEMOVE = 0x0200;
        public const int WM_LBUTTONDOWN = 0x0201;
        public const int WM_WINDOWPOSCHANGING = 0x0046;
        public const int WM_SYSCOMMAND = 0x0112;
        public const int SC_MINIMIZE = 0xF020;

        // Hit-test results
        public const int HTERROR = -2;
        public const int HTTRANSPARENT = -1;
        public const int HTNOWHERE = 0;
        public const int HTCLIENT = 1;
        public const int HTCAPTION = 2;
        public const int HTLEFT = 10;
        public const int HTRIGHT = 11;
        public const int HTTOP = 12;
        public const int HTTOPLEFT = 13;
        public const int HTTOPRIGHT = 14;
        public const int HTBOTTOM = 15;
        public const int HTBOTTOMLEFT = 16;
        public const int HTBOTTOMRIGHT = 17;

        // Window Styles
        public const int GWL_STYLE = -16;
        public const int GWL_EXSTYLE = -20;

        public const int WS_POPUP = unchecked((int)0x80000000);
        public const int WS_VISIBLE = 0x10000000;
        public const int WS_EX_TOOLWINDOW = 0x00000080;
        public const int WS_EX_NOACTIVATE = 0x08000000;
        public const int WS_EX_TRANSPARENT = 0x00000020;

        // SetWindowPos Flags
        public static readonly IntPtr HWND_TOP = new IntPtr(0);
        public static readonly IntPtr HWND_BOTTOM = new IntPtr(1);
        public static readonly IntPtr HWND_TOPMOST = new IntPtr(-1);

        public const uint SWP_NOSIZE = 0x0001;
        public const uint SWP_NOMOVE = 0x0002;
        public const uint SWP_NOZORDER = 0x0004;
        public const uint SWP_NOREDRAW = 0x0008;
        public const uint SWP_NOACTIVATE = 0x0010;
        public const uint SWP_SHOWWINDOW = 0x0040;
        public const uint SWP_HIDEWINDOW = 0x0080;

        // Hotkey Modifiers
        public const uint MOD_ALT = 0x0001;
        public const uint MOD_CONTROL = 0x0002;
        public const uint MOD_SHIFT = 0x0004;
        public const uint MOD_WIN = 0x0008;
        public const uint MOD_NOREPEAT = 0x4000;

        // Shell Recycle Bin Operation
        public const uint FO_DELETE = 0x0003;
        public const ushort FOF_ALLOWUNDO = 0x0040;
        public const ushort FOF_NOCONFIRMATION = 0x0010;
        public const ushort FOF_SILENT = 0x0004;
        public const ushort FOF_WANTMAPPINGHANDLE = 0x0020;

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Auto)]
        public struct SHFILEOPSTRUCT
        {
            public IntPtr hwnd;
            public uint wFunc;
            [MarshalAs(UnmanagedType.LPWStr)]
            public string pFrom;
            [MarshalAs(UnmanagedType.LPWStr)]
            public string? pTo;
            public ushort fFlags;
            [MarshalAs(UnmanagedType.Bool)]
            public bool fAnyOperationsAborted;
            public IntPtr hNameMappings;
            [MarshalAs(UnmanagedType.LPWStr)]
            public string? lpszProgressTitle;
        }

        [DllImport("shell32.dll", CharSet = CharSet.Auto)]
        public static extern int SHFileOperation(ref SHFILEOPSTRUCT FileOp);

        [DllImport("shell32.dll")]
        public static extern void SHFreeNameMappings(IntPtr hNameMappings);

        [DllImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

        public const uint GW_HWNDPREV = 3;

        [StructLayout(LayoutKind.Sequential)]
        public struct POINT
        {
            public int X;
            public int Y;
        }

        [DllImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static extern bool GetCursorPos(out POINT lpPoint);

        [DllImport("user32.dll")]
        public static extern IntPtr GetWindow(IntPtr hWnd, uint uCmd);

        [DllImport("user32.dll", SetLastError = true)]
        public static extern IntPtr GetWindowLongPtr(IntPtr hWnd, int nIndex);

        [DllImport("user32.dll", SetLastError = true)]
        public static extern IntPtr SetWindowLongPtr(IntPtr hWnd, int nIndex, IntPtr dwNewLong);

        [DllImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);

        [DllImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static extern bool UnregisterHotKey(IntPtr hWnd, int id);

        // DWM System Backdrop (Win11 22H2+)
        public const int DWMWA_SYSTEMBACKDROP_TYPE = 38;
        public const int DWMSBT_AUTO = 0;
        public const int DWMSBT_NONE = 1;
        public const int DWMSBT_MAINWINDOW = 2; // Mica
        public const int DWMSBT_TRANSIENTWINDOW = 3; // Acrylic
        public const int DWMSBT_TABBEDWINDOW = 4; // Mica Alt

        // Shell File Info Flags
        public const uint SHGFI_ICON = 0x000000100;
        public const uint SHGFI_SMALLICON = 0x000000001;
        public const uint SHGFI_LARGEICON = 0x000000000;
        public const uint SHGFI_USEFILEATTRIBUTES = 0x000000010;
        public const uint FILE_ATTRIBUTE_NORMAL = 0x00000080;
        public const uint FILE_ATTRIBUTE_DIRECTORY = 0x00000010;

        [StructLayout(LayoutKind.Sequential)]
        public struct WINDOWPOS
        {
            public IntPtr hwnd;
            public IntPtr hwndInsertAfter;
            public int x;
            public int y;
            public int cx;
            public int cy;
            public uint flags;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Auto)]
        public struct SHFILEINFO
        {
            public IntPtr hIcon;
            public int iIcon;
            public uint dwAttributes;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)]
            public string szDisplayName;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 80)]
            public string szTypeName;
        }

        [DllImport("shell32.dll", CharSet = CharSet.Auto)]
        public static extern IntPtr SHGetFileInfo(string pszPath, uint dwFileAttributes, ref SHFILEINFO psfi, uint cbFileInfo, uint uFlags);

        [DllImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static extern bool DestroyIcon(IntPtr hIcon);

        [DllImport("dwmapi.dll", PreserveSig = true)]
        public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

        // ── 前台窗口 / 显示器（「全屏应用前置时让位」用） ────────────────────

        [DllImport("user32.dll")]
        public static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static extern bool IsWindowVisible(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

        [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)]
        public static extern int GetClassName(IntPtr hWnd, System.Text.StringBuilder lpClassName, int nMaxCount);

        [StructLayout(LayoutKind.Sequential)]
        public struct RECT
        {
            public int Left;
            public int Top;
            public int Right;
            public int Bottom;
        }

        [DllImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);

        public const int MONITOR_DEFAULTTONEAREST = 2;

        [DllImport("user32.dll")]
        public static extern IntPtr MonitorFromWindow(IntPtr hwnd, uint dwFlags);

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Auto)]
        public struct MONITORINFOEX
        {
            public int cbSize;
            public RECT rcMonitor;
            public RECT rcWork;
            public uint dwFlags;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
            public string szDevice;
        }

        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static extern bool GetMonitorInfo(IntPtr hMonitor, ref MONITORINFOEX lpmi);

        /// <summary>取窗口类名；失败返回空串（探测用途，不该抛到 UI 外面去）。</summary>
        public static string GetWindowClassName(IntPtr hWnd)
        {
            var sb = new System.Text.StringBuilder(256);
            return GetClassName(hWnd, sb, sb.Capacity) > 0 ? sb.ToString() : string.Empty;
        }

        /// <summary>
        /// 按档位设置窗口背景材质。做 warm-up 意义上的幂等：重复调用同一档位无副作用。
        /// ⚠️ 仅在窗口未设 <c>AllowsTransparency=True</c> 时才有可见效果；本项目的分区/顶栏
        /// 都是分层窗口，DWM 会静默拒绝（返回值 HRESULT 非 0），这里刻意忽略返回值。
        /// </summary>
        public static void ApplyBackdrop(IntPtr hwnd, int backdropType)
        {
            if (hwnd == IntPtr.Zero) return;
            try
            {
                DwmSetWindowAttribute(hwnd, DWMWA_SYSTEMBACKDROP_TYPE, ref backdropType, sizeof(int));
            }
            catch
            {
                // 忽略非 Win11 22H2 平台异常
            }
        }

        /// <summary>
        /// 请求 Windows 11 DWM 系统级 Acrylic 亚克力背景模糊。
        /// ⚠️ 对 <c>AllowsTransparency=True</c> 的分层窗口无效（DWM 静默拒绝），
        /// 保留调用只为未来切换窗口模型；当前视觉遮挡完全由卡片自身的 alpha 承担。
        /// </summary>
        public static void ApplyAcrylic(IntPtr hwnd)
        {
            if (hwnd == IntPtr.Zero) return;
            try
            {
                int backdropType = DWMSBT_TRANSIENTWINDOW; // 3: Acrylic
                DwmSetWindowAttribute(hwnd, DWMWA_SYSTEMBACKDROP_TYPE, ref backdropType, sizeof(int));
            }
            catch
            {
                // 忽略非 Win11 22H2 平台异常
            }
        }

        /// <summary>
        /// 安全将文件或目录移动到 Windows 回收站。
        /// </summary>
        public static bool SendToRecycleBin(string path) => TrySendToRecycleBin(path, out _);

        /// <summary>
        /// 移入回收站，并尽量交回它在回收站里的实际路径（Ctrl+Z 靠它捡回来）。
        /// 壳层的改名映射优先；没有映射时再按 <c>$I</c> 索引对原路径。
        /// </summary>
        public static bool TrySendToRecycleBin(string path, out string? recycledPath)
        {
            recycledPath = null;
            try
            {
                var fileOp = new SHFILEOPSTRUCT
                {
                    wFunc = FO_DELETE,
                    pFrom = path + '\0' + '\0', // 必须双 null 结尾
                    fFlags = (ushort)(FOF_ALLOWUNDO | FOF_NOCONFIRMATION | FOF_SILENT | FOF_WANTMAPPINGHANDLE),
                    hNameMappings = IntPtr.Zero
                };
                int result = SHFileOperation(ref fileOp);
                string? mapped = TakeMappedNewPath(fileOp.hNameMappings);
                if (result != 0 || fileOp.fAnyOperationsAborted) return false;

                if (!string.IsNullOrEmpty(mapped) && (File.Exists(mapped) || Directory.Exists(mapped)))
                    recycledPath = mapped;
                else
                    recycledPath = RecycleBinIndex.LocateFor(path);
                return true;
            }
            catch
            {
                return false;
            }
        }

        /// <summary>
        /// <c>hNameMappings</c> 是「个数 + 指向 SHNAMEMAPPING 数组的指针」。用完必须释放。
        /// </summary>
        private static string? TakeMappedNewPath(IntPtr handle)
        {
            if (handle == IntPtr.Zero) return null;
            try
            {
                int count = Marshal.ReadInt32(handle);
                if (count <= 0) return null;
                IntPtr array = Marshal.ReadIntPtr(handle, IntPtr.Size);
                if (array == IntPtr.Zero) return null;
                // SHNAMEMAPPING: pszOldPath, pszNewPath, cchOldPath, cchNewPath
                IntPtr newPath = Marshal.ReadIntPtr(array, IntPtr.Size);
                return newPath == IntPtr.Zero ? null : Marshal.PtrToStringUni(newPath);
            }
            catch
            {
                return null;
            }
            finally
            {
                try { SHFreeNameMappings(handle); }
                catch { /* 映射句柄已经不可用时，别让删除本身失败 */ }
            }
        }
    }
}
