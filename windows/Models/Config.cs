using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Nodes;
using DeskIsle.Services;

namespace DeskIsle.Models
{
    public partial class Config
    {
        private static readonly JsonSerializerOptions JsonOptions = new()
        {
            WriteIndented = true,
            PropertyNameCaseInsensitive = true
        };

        private readonly string _configDir;
        private readonly string _configPath;
        private readonly string _bakPath;
        private FileSystemWatcher? _watcher;
        private DateTime _lastSaveTime = DateTime.MinValue;
        private readonly object _lock = new();

        public event Action? OnConfigChanged;

        /// <summary>
        /// 把配置变更通知派发到 UI 线程的钩子。FileSystemWatcher 的回调在线程池线程，
        /// 直接 Invoke UI 订阅者（UpdateAllTopBars / ApplyCardBackground）会抛跨线程异常；
        /// 后台线程上的未处理异常**不弹窗、直接终止进程**，表现就是「跑一会儿无声消失」。
        /// 由 App 启动时注入；单测未注入时原地执行，保持纯逻辑可测。
        /// </summary>
        public Action<Action>? UiDispatcher { get; set; }

        public JsonObject Raw { get; private set; } = new();
        public List<PartitionModel> Partitions { get; private set; } = new();
        public Dictionary<string, object> Settings { get; private set; } = new();

        /// <summary>
        /// 分区显隐（幽灵模式）。多显示器下<b>按显示器独立</b>：键 = 显示器 DeviceName。
        /// 内存态，不落盘（重启后默认全部显示）。
        /// </summary>
        private readonly HashSet<string> _hiddenScreens = new();

        public int Revision { get; private set; }

        /// <summary>指定显示器上的分区当前是否处于隐藏态。</summary>
        public bool IsScreenHidden(string deviceName) => _hiddenScreens.Contains(deviceName);

        public void SetScreenHidden(string deviceName, bool hidden)
        {
            if (string.IsNullOrEmpty(deviceName)) return;
            if (hidden) _hiddenScreens.Add(deviceName);
            else _hiddenScreens.Remove(deviceName);
        }

        public void ToggleScreenHidden(string deviceName)
            => SetScreenHidden(deviceName, !IsScreenHidden(deviceName));

        /// <summary>显示器拔出后清理其隐藏态，避免设备名被复用导致误判。</summary>
        public void PruneHiddenScreens(IEnumerable<string> aliveDeviceNames)
        {
            var keep = new HashSet<string>(aliveDeviceNames);
            _hiddenScreens.IntersectWith(keep);
        }

        /// <summary>
        /// 单分区「关闭」（仅隐藏窗口，不删除数据）。与按屏幽灵模式同口径：
        /// **内存态、不落盘**，重启后全部恢复显示，因此不会往配置里塞 mac 不认识的字段。
        /// 状态放在 <see cref="PartitionHiddenState"/> 这个纯逻辑类里，便于单测覆盖。
        /// </summary>
        private readonly PartitionHiddenState _hiddenPartitions = new();

        public bool IsPartitionHidden(string id) => _hiddenPartitions.IsHidden(id);

        public void SetPartitionHidden(string id, bool hidden) => _hiddenPartitions.SetHidden(id, hidden);

        public int HiddenPartitionCount => _hiddenPartitions.Count;

        /// <summary>恢复所有被单独关闭的分区（托盘「显示所有分区」）。</summary>
        public void ClearHiddenPartitions() => _hiddenPartitions.Clear();

        /// <summary>分区被删除后清掉残留 id，避免集合无限增长。</summary>
        public void PruneHiddenPartitions(IEnumerable<string> aliveIds) => _hiddenPartitions.Prune(aliveIds);

        /// <summary>拖动 / 缩放时靠近屏幕边缘或邻近分区自动吸附。键名 <c>snapToEdges</c>。</summary>
        public bool EdgeSnapping => GetSetting("snapToEdges", true);
        /// <summary>折叠分区悬停时临时展开预览。键名 <c>hoverPeekCollapsed</c>。</summary>
        public bool HoverPreview => GetSetting("hoverPeekCollapsed", true);
        /// <summary>显示 / 隐藏分区热键。键名 <c>globalShortcut</c>。</summary>
        public string GlobalHotkey => GetSetting("globalShortcut", "Alt+D");

        /// <summary>
        /// 横排最大列数 —— 取值范围、默认值必须与 macOS <c>Config.maxColumns</c> /
        /// Electron <c>settings.maxColumns</c> **完全一致**（4 ~ 6，默认 5）。
        ///
        /// ⚠️ 这里曾经是 <c>Clamp(x, 4, 8)</c>，而另两端是 <c>[4, 6]</c>：
        /// 同一份配置（<c>maxColumns = 7</c>）在 Windows 上排 7 列、在 mac / Electron 上排 6 列，
        /// 跨端导入同一份备份会得到两种布局。列数是描述 Removes 三端一致性的基础，必须收敛。
        /// </summary>
        public int MaxColumns => Math.Clamp(GetSetting("maxColumns", 5), 4, 6);

        /// <summary>
        /// 分区密码空闲自动锁时长（分钟）：0 = 关闭空闲锁（锁屏 / 睡眠仍立即遮）。
        /// 与 mac <c>Config.passcodeAutoLockMinutes</c> 同源，非法值归一为 5。
        /// </summary>
        public int PasscodeAutoLockMinutes
            => PasscodeAutoLock.Normalize(GetSetting("passcodeAutoLockMinutes", PasscodeAutoLock.DefaultMinutes));

        /// <summary>
        /// 横排列高方向 —— **只影响「顶部横向排序」（top）**：
        /// <c>leftToRight</c> = 左侧最高、向右依次递减或相等（默认）；
        /// <c>rightToLeft</c> = 右侧最高、向左依次递减或相等。
        ///
        /// 读取时对未知值回退到默认，老配置无需迁移。与 mac / Electron 同键名。
        ///
        /// ⚠️ 受分区顺序限制，方向**不总是做得到**（末位是全序列最高分区时，最后一列必然最高
        /// ⇒「左侧最高」无解），此时由 <c>LayoutEngine.BalancedColumnRanges</c> 退化为「违例最小」。
        /// </summary>
        public string TopHeightOrder
        {
            get
            {
                var v = GetSetting("topHeightOrder", "leftToRight");
                return string.Equals(v, "rightToLeft", StringComparison.OrdinalIgnoreCase)
                    ? "rightToLeft"
                    : "leftToRight";
            }
        }

        public string PartitionWidthMode => GetSetting("partitionWidthMode", "auto");
        public double CustomPartitionWidth => GetSetting("customPartitionWidth", 280.0);
        public double DefaultPartitionHeight => Math.Max(140.0, GetSetting("defaultPartitionHeight", 200.0));

        /// <summary>
        /// 分区最小高度（全局）：**新建分区**的初始高度、**自适应高度**算出的高度都不会低于它。
        ///
        /// 未显式设置时**跟随 <see cref="DefaultPartitionHeight"/>**（默认 200）：
        /// 老配置无需迁移、升级后行为不变，且符合「默认与分区默认高度一致」的预期 ——
        /// 用户改「默认高度」而从未碰过这一项时，下限跟着走。
        /// 一旦用户显式设定过，就以设定值为准，不再随默认高度变化。
        /// 硬下限同样取 140（与默认高度的可输入下限一致），避免把分区压得只剩标题栏。
        /// 键名 <c>minPartitionHeight</c>，与 mac 基线一致。
        /// </summary>
        public double MinPartitionHeight
        {
            get
            {
                double v = GetSetting("minPartitionHeight", -1.0);
                return v < 0 ? DefaultPartitionHeight : Math.Max(140.0, v);
            }
        }

        /// <summary>
        /// 分区背景不透明度（全局，滑动可调）：0 = 最通透（仅毛玻璃），1 = 深色实底。
        /// 默认值来自 <see cref="WindowsTheme.DefaultPartitionBgOpacity"/>（Windows 专属皮肤层），
        /// 唯一来源；默认 0.95 —— Windows 分层窗口没有 Acrylic 模糊兜底，太低会把亮蓝壁纸上的
        /// 桌面图标/文件名直接透进分区正文。详见该常量的注释。
        /// 只有用户显式拖过滑杆才会把值存进 <c>partitionBgOpacity</c>，老配置未存过即自动采用新默认。
        /// </summary>
        public double PartitionBgOpacity => Math.Clamp(
            GetSetting("partitionBgOpacity", WindowsTheme.DefaultPartitionBgOpacity), 0.0, 1.0);

        /// <summary>
        /// Windows 专属界面主题：system / light / dark。mac 端读到这个键会原样透传。
        /// 读侧归一化，写侧只写规范值 —— 旧配置里手输的 "Dark " / "foo" 不会污染文件。
        /// </summary>
        public string ThemeMode
            => WindowsTheme.ToSettingValue(
                WindowsTheme.ParseMode(GetSetting(WindowsTheme.SettingKey, WindowsTheme.DefaultValue)));

        /// <summary>写主题设置（自动 Save + 触发 OnConfigChanged）。</summary>
        public void SetThemeMode(string mode)
            => SetSetting(WindowsTheme.SettingKey,
                WindowsTheme.ToSettingValue(WindowsTheme.ParseMode(mode)));

    }
}
