using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Automation;
using DeskIsle.Models;
using DeskIsle.Services;

namespace DeskIsle.Views
{
    public sealed partial class PartitionSettingsDialog : Window
    {
        // MARK: - 尺寸步进

        /// <summary>
        /// 依据锁定状态启用 / 禁用尺寸控件，并把「为什么不能改」直接写在副标题上。
        ///
        /// 分两种锁定来源分别措辞 —— 只说「已锁定」的话，分区锁用户会去翻全局设置，
        /// 屏幕锁用户会去翻分区标题栏，两边都找不到（对应 mac 端同一处理）。
        /// </summary>
        private void UpdateSizeEnabled()
        {
            bool screenLocked = _config.IsScreenLocked(_model.ScreenId);
            bool partitionLocked = _lockedCheck.IsChecked == true;
            bool canEdit = !screenLocked && !partitionLocked;

            _widthBox.IsEnabled = canEdit;
            _heightBox.IsEnabled = canEdit;

            _sizeHint.Text = canEdit
                ? "宽 × 高（像素）"
                : screenLocked
                    ? "本屏已锁定：请先在导航栏或托盘菜单解锁本屏"
                    : "分区已锁定：取消下方「行为」里的「锁定该分区」后即可调整尺寸";
        }

        private void StepSize(int axis, double delta)
        {
            CommitSize();   // 先落定用户手输的值，再基于它加减
            double current = axis == 0 ? _model.Width : _model.Height;
            double next = axis == 0
                ? Math.Max(MinPartitionWidth, current + delta)
                : Math.Max(MinPartitionHeight, current + delta);

            if (axis == 0)
            {
                _model.Width = next;
                _model.IsCustomWidth = true;   // 面板手改宽度 = 宽度固定
                _widthBox.Text = ((int)Math.Round(next)).ToString();
            }
            else
            {
                _model.Height = next;
                _heightBox.Text = ((int)Math.Round(next)).ToString();
            }
        }

        private void CommitSize()
        {
            if (double.TryParse(_widthBox.Text.Trim(), out double w))
            {
                double clamped = Math.Max(MinPartitionWidth, w);
                _model.Width = clamped;
                _model.IsCustomWidth = true;   // 面板手改宽度 = 宽度固定
                _widthBox.Text = ((int)Math.Round(clamped)).ToString();
            }
            else
            {
                _widthBox.Text = ((int)Math.Round(_model.Width)).ToString();
            }

            if (double.TryParse(_heightBox.Text.Trim(), out double h))
            {
                double clamped = Math.Max(MinPartitionHeight, h);
                _model.Height = clamped;
                _heightBox.Text = ((int)Math.Round(clamped)).ToString();
            }
            else
            {
                _heightBox.Text = ((int)Math.Round(_model.Height)).ToString();
            }
        }

    }
}
