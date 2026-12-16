using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using DeskIsle.Controls;
using DeskIsle.Models;
using DeskIsle.Native;
using DeskIsle.Services;

namespace DeskIsle.Views
{
    public partial class PartitionWindow : Window
    {
        // MARK: - Win32 8向非客户区缩放与双击
        private IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
        {
            switch (msg)
            {
                case Win32.WM_NCHITTEST:
                    // 分区自身锁定 或 本屏锁定 → 都不给缩放命中区
                    if (IsLockedHere)
                    {
                        handled = false;
                        return IntPtr.Zero;
                    }

                    int x = unchecked((short)(long)lParam);
                    int y = unchecked((short)((long)lParam >> 16));
                    var clientPoint = PointFromScreen(new Point(x, y));

                    // 四个拐角判断
                    if (clientPoint.X <= CornerMargin && clientPoint.Y <= CornerMargin)
                    {
                        handled = true;
                        return (IntPtr)Win32.HTTOPLEFT;
                    }
                    if (clientPoint.X >= ActualWidth - CornerMargin && clientPoint.Y <= CornerMargin)
                    {
                        handled = true;
                        return (IntPtr)Win32.HTTOPRIGHT;
                    }
                    if (clientPoint.X <= CornerMargin && clientPoint.Y >= ActualHeight - CornerMargin)
                    {
                        handled = true;
                        return (IntPtr)Win32.HTBOTTOMLEFT;
                    }
                    if (clientPoint.X >= ActualWidth - CornerMargin && clientPoint.Y >= ActualHeight - CornerMargin)
                    {
                        handled = true;
                        return (IntPtr)Win32.HTBOTTOMRIGHT;
                    }

                    // 四边判断
                    if (clientPoint.Y <= ResizeMargin)
                    {
                        handled = true;
                        return (IntPtr)Win32.HTTOP;
                    }
                    if (clientPoint.Y >= ActualHeight - ResizeMargin)
                    {
                        handled = true;
                        return (IntPtr)Win32.HTBOTTOM;
                    }
                    if (clientPoint.X <= ResizeMargin)
                    {
                        handled = true;
                        return (IntPtr)Win32.HTLEFT;
                    }
                    if (clientPoint.X >= ActualWidth - ResizeMargin)
                    {
                        handled = true;
                        return (IntPtr)Win32.HTRIGHT;
                    }

                    // 标题栏拖拽区域（**只有这一条能拖窗口**）
                    //
                    // ⚠️ 必须避开右侧那排按钮：整条 44px 无差别返回 HTCAPTION 的话，按下鼠标会被
                    // Windows 判成「非客户区」消息（WM_NCLBUTTONDOWN），WPF 控件收不到
                    // WM_LBUTTONDOWN —— 表现是「标题栏按钮全都点不动，只会拖着窗口跑」。
                    if (clientPoint.Y <= HeaderDragHeight)
                    {
                        handled = true;
                        return IsOverElement(clientPoint, HeaderActions)
                            ? (IntPtr)Win32.HTCLIENT      // 按钮自己收点击
                            : (IntPtr)Win32.HTCAPTION;    // 其余（标题 / 空白）拖窗口
                    }
                    break;

                case Win32.WM_NCLBUTTONDBLCLK:
                    // 双击边缘的三条「一键改尺寸」捷径同样受锁定约束
                    if (IsLockedHere) break;
                    int hitArea = wParam.ToInt32();
                    if (hitArea == Win32.HTBOTTOM)
                    {
                        // 双击底边：自适应高度（双击是显式操作 → 折叠时顺势展开）
                        AutoFit(expandIfCollapsed: true);
                        handled = true;
                    }
                    else if (hitArea == Win32.HTRIGHT)
                    {
                        ResetWidth(LayoutEngine.DefaultPartitionWidth);
                        handled = true;
                    }
                    else if (hitArea == Win32.HTCAPTION)
                    {
                        // 标题栏整条都是 HTCAPTION，双击消息走的是「非客户区」，
                        // WPF 侧的 MouseLeftButtonDown 收不到 —— 重命名必须在这里补上。
                        int dx = unchecked((short)(long)lParam);
                        int dy = unchecked((short)((long)lParam >> 16));
                        if (IsOverElement(PointFromScreen(new Point(dx, dy)), TitleArea))
                        {
                            BeginTitleRename();
                        }
                        else
                        {
                            ToggleCollapse();
                        }
                        handled = true;
                    }
                    break;

                // MARK: - P2: Win+D 桌面常驻与穿透防护
                case Win32.WM_WINDOWPOSCHANGING:
                    // 按本分区所在显示器的显隐态判断（多屏下每屏独立）
                    if (!_config.IsScreenHidden(ScreenId) && !Model.IsAlwaysOnTop)
                    {
                        try
                        {
                            var pos = Marshal.PtrToStructure<Win32.WINDOWPOS>(lParam);
                            // 如果系统尝试隐藏非幽灵模式的常规浮岛 (如按下 Win+D 显示桌面)，清除隐藏标记保持常驻
                            if ((pos.flags & Win32.SWP_HIDEWINDOW) != 0)
                            {
                                pos.flags &= ~Win32.SWP_HIDEWINDOW;
                                Marshal.StructureToPtr(pos, lParam, true);
                                handled = true;
                            }
                        }
                        catch { }
                    }
                    break;

                case Win32.WM_ACTIVATE:
                    if ((wParam.ToInt32() & 0xFFFF) == Win32.WA_INACTIVE && !Model.IsAlwaysOnTop)
                    {
                        DeactivateToDesktop();
                    }
                    break;

                case Win32.WM_SYSCOMMAND:
                    // 拦截针对浮岛窗口的系统级最小化指令
                    if ((wParam.ToInt32() & 0xFFF0) == Win32.SC_MINIMIZE)
                    {
                        handled = true;
                        return IntPtr.Zero;
                    }
                    break;
            }

            return IntPtr.Zero;
        }

    }
}
