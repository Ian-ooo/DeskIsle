using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Threading;
using System.Windows;
using System.Windows.Forms;
using System.Windows.Interop;
using System.Windows.Threading;
using DeskIsle.Controls;
using DeskIsle.Models;
using DeskIsle.Native;
using DeskIsle.Services;
using DeskIsle.Views;
using Application = System.Windows.Application;

namespace DeskIsle
{
    public partial class App : Application
    {
        // MARK: - 崩溃兜底

        private static string? _lastCrashSignature;
        private static DateTime _lastCrashTime;

        private void OnDispatcherUnhandledException(object sender, DispatcherUnhandledExceptionEventArgs e)
        {
            WriteCrashLog("UI", e.Exception);
            e.Handled = true;   // 别让一次偶发异常直接杀掉整个应用
        }

        private void OnUnhandledException(object sender, UnhandledExceptionEventArgs e)
            => WriteCrashLog("Background", e.ExceptionObject as Exception);

        /// <summary>
        /// 崩溃日志落到 %APPDATA%\DeskIsle\crash.log。同一异常 1 分钟内只记一次，
        /// 免得定时器每拍抛一次把日志撑爆。
        /// </summary>
        private static void WriteCrashLog(string source, Exception? ex)
        {
            if (ex == null) return;
            try
            {
                var sig = source + "|" + ex.GetType().FullName + "|" + ex.StackTrace;
                var now = DateTime.Now;
                if (sig == _lastCrashSignature && (now - _lastCrashTime).TotalMinutes < 1) return;
                _lastCrashSignature = sig;
                _lastCrashTime = now;

                var dir = System.IO.Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "DeskIsle");
                System.IO.Directory.CreateDirectory(dir);
                System.IO.File.AppendAllText(System.IO.Path.Combine(dir, "crash.log"),
                    $"[{now:yyyy-MM-dd HH:mm:ss}] {source}: {ex}\n\n");
            }
            catch { }
        }

    }
}
