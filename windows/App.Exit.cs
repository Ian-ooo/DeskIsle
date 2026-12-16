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
        // MARK: - 退出

        public void QuitApp()
        {
            _config.Save();
            _notifyIcon?.Dispose();
            _hotKeyManager?.Dispose();
            _hotkeySource?.Dispose();
            _singleInstanceMutex?.ReleaseMutex();
            Shutdown();
        }

        protected override void OnExit(ExitEventArgs e)
        {
            try
            {
                Microsoft.Win32.SystemEvents.DisplaySettingsChanged -= OnDisplaySettingsChanged;
                Microsoft.Win32.SystemEvents.PowerModeChanged -= OnPowerModeChanged;
                Microsoft.Win32.SystemEvents.SessionSwitch -= OnSessionSwitch;
                Microsoft.Win32.SystemEvents.UserPreferenceChanged -= OnUserPreferenceChanged;
                ThemeManager.Changed -= OnThemeChanged;
                _themeCheckTimer?.Stop();
                _hotkeySource?.RemoveHook(OnSystemMessage);
            }
            catch { }
            _passcodeAutoTimer?.Stop();
            _notifyIcon?.Dispose();
            _hotKeyManager?.Dispose();
            _hotkeySource?.Dispose();
            base.OnExit(e);
        }
    }
}
