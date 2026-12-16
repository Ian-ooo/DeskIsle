namespace DeskIsle.Services
{
    /// <summary>
    /// 「分区设置 → 隐私遮挡」的显示判据（纯逻辑，不碰 WPF）。
    /// 未设密码只显示「输入密码」一行；已设密码后同时显示修改、移除、忘记密码三行。
    /// </summary>
    public static class PasscodeSectionState
    {
        /// <summary>未设密码时只显示「输入密码」这一行。</summary>
        public static bool ShowSetRow(bool hasPasscode) => !hasPasscode;

        /// <summary>已设密码后，修改 / 移除 / 忘记密码各占一行，同时显示。</summary>
        public static bool ShowManageRows(bool hasPasscode) => hasPasscode;
    }
}
