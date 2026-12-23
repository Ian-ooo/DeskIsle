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
        // ── 历史快照（滚动备份）────────────────────────────────────────────
        private const int HistoryMax = 20;
        /// <summary>同一分钟内只留一份：拖动分区、连续调设置会高频保存，没有这个闸门会瞬间用满名额。</summary>
        private const int HistoryMinIntervalMs = 60_000;

        public string HistoryDir => Path.Combine(_configDir, "history");
        private DateTime _lastHistoryAt = DateTime.MinValue;

        /// <summary>
        /// 把**当前磁盘上这一份**配置复制进 <c>history/</c>。
        ///
        /// 必须在「写入新配置之前」调用 —— 快照的意义就是「改坏之前长什么样」。
        /// <paramref name="force"/> 用于「恢复历史」：恢复本身也要先留一份，
        /// 这样点错了还能再回滚，而不是一次单向操作。
        /// </summary>
        public void PushHistorySnapshot(bool force = false)
        {
            try
            {
                if (!File.Exists(_configPath)) return;

                var now = DateTime.Now;
                if (!force && (now - _lastHistoryAt).TotalMilliseconds < HistoryMinIntervalMs) return;

                Directory.CreateDirectory(HistoryDir);
                string target = Path.Combine(HistoryDir, $"deskisle_config-{now:yyyyMMdd-HHmmss}.json");
                File.Copy(_configPath, target, true);
                _lastHistoryAt = now;

                // 超出上限就删最旧的几份
                var files = new DirectoryInfo(HistoryDir)
                    .GetFiles("deskisle_config-*.json")
                    .OrderByDescending(f => f.LastWriteTime)
                    .ToList();
                for (int i = HistoryMax; i < files.Count; i++)
                {
                    try { files[i].Delete(); } catch { }
                }
            }
            catch (Exception ex)
            {
                System.Diagnostics.Debug.WriteLine($"[DeskIsle] PushHistorySnapshot failed: {ex.Message}");
            }
        }

        /// <summary>列出历史快照，新的在前。用户想「回到刚才那一下」远比回滚到三天前常见。</summary>
        public List<(string Name, DateTime Time, long Size)> ListHistorySnapshots()
        {
            var result = new List<(string, DateTime, long)>();
            try
            {
                if (!Directory.Exists(HistoryDir)) return result;
                foreach (var f in new DirectoryInfo(HistoryDir).GetFiles("deskisle_config-*.json"))
                {
                    result.Add((f.Name, f.LastWriteTime, f.Length));
                }
                result.Sort((a, b) => b.Item2.CompareTo(a.Item2));
            }
            catch { }
            return result;
        }

        /// <summary>
        /// 恢复某份历史快照（<paramref name="name"/> 为空则取最近一份）。
        /// 成功时把配置重新加载进内存，并触发 <see cref="OnConfigChanged"/>。
        /// </summary>
        public bool RestoreHistorySnapshot(string? name, out string restored, out string error)
        {
            restored = string.Empty;
            error = string.Empty;
            try
            {
                var snapshots = ListHistorySnapshots();
                if (snapshots.Count == 0)
                {
                    error = "尚无可恢复的历史快照";
                    return false;
                }

                string targetName = string.IsNullOrWhiteSpace(name) ? snapshots[0].Name : name!;
                string targetPath = Path.Combine(HistoryDir, targetName);
                if (!File.Exists(targetPath))
                {
                    error = $"快照不存在：{targetName}";
                    return false;
                }

                string json = File.ReadAllText(targetPath);
                var node = JsonNode.Parse(json);
                if (node is not JsonObject obj)
                {
                    error = "快照内容不是合法配置";
                    return false;
                }

                // 恢复动作本身也先留一份，保证「点错了还能回去」
                PushHistorySnapshot(true);

                lock (_lock)
                {
                    // 同样走原子提交：快照里若混进脏数据，也不该把内存状态搞成半成品
                    ApplyRaw(obj);
                    // layoutPresets 若落在 settings 里，Save() 前先搬回顶层。
                    NormalizeKeyLocations();
                }
                Save();
                restored = targetName;
                OnConfigChanged?.Invoke();
                return true;
            }
            catch (Exception ex)
            {
                error = ex.Message;
                return false;
            }
        }

        /// <summary>
        /// 指定显示器的对齐模式（多显示器下每屏独立）。
        /// 存放于 <c>settings.alignModeByScreen[deviceName]</c>；未设置时为 <c>top</c>。
        /// </summary>
        public string AlignModeFor(string? screenId)
        {
            if (!string.IsNullOrEmpty(screenId) && Settings.TryGetValue("alignModeByScreen", out var val))
            {
                try
                {
                    if (val is JsonElement elem && elem.ValueKind == JsonValueKind.Object)
                    {
                        if (elem.TryGetProperty(screenId, out var m) && m.ValueKind == JsonValueKind.String)
                        {
                            var s = m.GetString();
                            if (!string.IsNullOrEmpty(s)) return s!;
                        }
                    }
                    else if (val is Dictionary<string, string> d &&
                             d.TryGetValue(screenId, out var s2) && !string.IsNullOrEmpty(s2))
                    {
                        return s2;
                    }
                }
                catch { }
            }
            return "top";
        }

        /// <summary>记录某显示器的对齐模式，写入 <c>alignModeByScreen</c>。</summary>
        public void SetAlignModeFor(string? screenId, string mode)
        {
            if (!string.IsNullOrEmpty(screenId))
            {
                var table = GetAlignModeTable();
                table[screenId] = mode;
                Settings["alignModeByScreen"] = table;
            }
            Save();
            OnConfigChanged?.Invoke();
        }

        /// <summary>读取按屏对齐模式表（自动兼容 JsonElement / 字典两种形态）。</summary>
        private Dictionary<string, string> GetAlignModeTable()
        {
            if (Settings.TryGetValue("alignModeByScreen", out var val))
            {
                try
                {
                    if (val is JsonElement elem && elem.ValueKind == JsonValueKind.Object)
                    {
                        return JsonSerializer.Deserialize<Dictionary<string, string>>(elem.GetRawText(), JsonOptions)
                               ?? new Dictionary<string, string>();
                    }
                    if (val is Dictionary<string, string> d)
                    {
                        return new Dictionary<string, string>(d);
                    }
                }
                catch { }
            }
            return new Dictionary<string, string>();
        }

        /// <summary>
        /// 读取某屏上次记录的逻辑尺寸（表 <c>logicalSizeByScreen</c>，与 mac 基线同一张表）。
        /// 兼容从磁盘读回来的 JsonElement / 字典两种形态；缺字段或非法值视为没有基线。
        /// </summary>
        public (double Width, double Height)? LogicalSizeFor(string stableKey)
        {
            if (string.IsNullOrEmpty(stableKey)) return null;
            var table = GetLogicalSizeTable();
            if (!table.TryGetValue(stableKey, out var wh)) return null;
            if (!wh.TryGetValue("width", out var w) || !wh.TryGetValue("height", out var h)) return null;
            return w > 0.5 && h > 0.5 ? (w, h) : null;
        }

        /// <summary>
        /// 记录某屏当前逻辑宽高。**只改内存**，落盘由调用方统一 <c>Save()</c>，
        /// 与 mac 的 <c>updateQuiet</c> 路径同口径（一次 heal 只写一次盘）。
        /// </summary>
        public void SetLogicalSizeFor(string stableKey, double width, double height)
        {
            if (string.IsNullOrEmpty(stableKey) || width <= 0.5 || height <= 0.5) return;
            var table = GetLogicalSizeTable();
            table[stableKey] = new Dictionary<string, double>(StringComparer.OrdinalIgnoreCase)
            {
                ["width"] = Math.Round(width, MidpointRounding.AwayFromZero),
                ["height"] = Math.Round(height, MidpointRounding.AwayFromZero)
            };
            Settings["logicalSizeByScreen"] = table;
        }

        private Dictionary<string, Dictionary<string, double>> GetLogicalSizeTable()
        {
            var result = new Dictionary<string, Dictionary<string, double>>(StringComparer.OrdinalIgnoreCase);
            if (!Settings.TryGetValue("logicalSizeByScreen", out var val)) return result;
            try
            {
                if (val is JsonElement elem && elem.ValueKind == JsonValueKind.Object)
                {
                    var parsed = JsonSerializer.Deserialize<Dictionary<string, Dictionary<string, double>>>(
                        elem.GetRawText(), JsonOptions);
                    if (parsed != null)
                        foreach (var kv in parsed)
                            result[kv.Key] = new Dictionary<string, double>(kv.Value, StringComparer.OrdinalIgnoreCase);
                }
                else if (val is Dictionary<string, Dictionary<string, double>> typed)
                {
                    foreach (var kv in typed)
                        result[kv.Key] = new Dictionary<string, double>(kv.Value, StringComparer.OrdinalIgnoreCase);
                }
                else if (val is Dictionary<string, object> loose)
                {
                    foreach (var kv in loose)
                    {
                        Dictionary<string, double>? wh = kv.Value switch
                        {
                            JsonElement e => JsonSerializer.Deserialize<Dictionary<string, double>>(e.GetRawText(), JsonOptions),
                            Dictionary<string, double> d => d,
                            _ => null
                        };
                        if (wh != null)
                            result[kv.Key] = new Dictionary<string, double>(wh, StringComparer.OrdinalIgnoreCase);
                    }
                }
            }
            catch { }
            return result;
        }

        /// <summary>指定显示器上分区是否被「锁定分区位置」（多屏独立）。</summary>
        public bool IsScreenLocked(string? screenId)
            => ScreenFlag("lockedByScreen", screenId, false);

        public void SetScreenLocked(string? screenId, bool locked)
            => SetScreenFlag("lockedByScreen", screenId, locked);

        /// <summary>主屏是否显示顶部导航栏。副屏永远不显示。</summary>
        public bool ShowTopBarFor(string? screenId)
        {
            if (!IsPrimaryScreen(screenId)) return false;
            return ScreenFlag("topBarByScreen", screenId, true);
        }

        private static bool IsPrimaryScreen(string? screenId)
        {
            if (string.IsNullOrEmpty(screenId)) return false;
            if (MonitorService.AllScreens().Length == 0) return false;
            var primaryId = MonitorService.DeviceIdOf(MonitorService.PrimaryScreen());
            return string.Equals(screenId, primaryId, StringComparison.OrdinalIgnoreCase);
        }

        public void SetShowTopBarFor(string? screenId, bool on)
            => SetScreenFlag("topBarByScreen", screenId, on);

        /// <summary>读「按屏布尔表」。表为空或这块屏没写时取 defaultValue。</summary>
        private bool ScreenFlag(string key, string? screenId, bool defaultValue)
        {
            if (Settings.TryGetValue(key, out var val))
            {
                var table = ToBoolTable(val);
                if (table.Count > 0)
                {
                    return (screenId != null && table.TryGetValue(screenId, out var b)) ? b : defaultValue;
                }
            }
            return defaultValue;
        }

        /// <summary>写「按屏布尔表」。</summary>
        private void SetScreenFlag(string key, string? screenId, bool on)
        {
            if (!string.IsNullOrEmpty(screenId))
            {
                var table = ToBoolTable(Settings.TryGetValue(key, out var v) ? v : null);
                table[screenId] = on;
                Settings[key] = table;
            }
            Save();
            OnConfigChanged?.Invoke();
        }

        private static Dictionary<string, bool> ToBoolTable(object? val)
        {
            try
            {
                if (val is JsonElement e && e.ValueKind == JsonValueKind.Object)
                {
                    return JsonSerializer.Deserialize<Dictionary<string, bool>>(e.GetRawText(), JsonOptions)
                           ?? new Dictionary<string, bool>();
                }
                if (val is Dictionary<string, bool> d) return new Dictionary<string, bool>(d);
            }
            catch { }
            return new Dictionary<string, bool>();
        }

        public double CalculateStandardWidth(double screenWidth)
        {
            if (PartitionWidthMode == "custom")
            {
                return CustomPartitionWidth > 0 ? CustomPartitionWidth : 280.0;
            }
            int cols = MaxColumns;
            // 预设表优先：常见分辨率的黄金值锚点（三端同字面量），命中即用；
            // 未命中（少见分辨率 / 列数被改过）回退实时计算 —— 计算仍是唯一真值。
            // ⚠️ 屏宽非正的 1920 兜底在下面公式里保留：miss 时行为与旧版完全一致。
            if (ScreenSizePresets.StandardWidth(screenWidth, cols) is double preset) return preset;
            // ⚠️ 间距必须引用 LayoutEngine.Gap —— SnappingManager 已明文要求复用，
            // 这里自己写数值会让「排版间距」与「吸附间距」悄悄分叉。
            double gap = LayoutEngine.Gap;
            double totalGaps = (cols + 1) * gap;
            double avail = screenWidth > 0 ? screenWidth : 1920.0;
            double calculated = Math.Floor((avail - totalGaps) / cols);
            return Math.Max(200.0, calculated);
        }

        public Config()
        {
            string appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
            _configDir = Path.Combine(appData, "DeskIsle");
            _configPath = Path.Combine(_configDir, "deskisle_config.json");
            _bakPath = Path.Combine(_configDir, "deskisle_config.json.bak");

            if (!Directory.Exists(_configDir))
            {
                Directory.CreateDirectory(_configDir);
            }

            Load();
            StartWatcher();
        }

        public bool Load()
        {
            lock (_lock)
            {
                try
                {
                    if (!File.Exists(_configPath))
                    {
                        InitDefaultConfig();
                        Save();
                        return true;
                    }

                    string json = File.ReadAllText(_configPath);
                    if (JsonNode.Parse(json) is JsonObject obj)
                    {
                        // 原子提交：解析全成功才换内存状态，见 ApplyRaw 的说明
                        ApplyRaw(obj);
                        SettleAfterLoad();
                        return true;
                    }

                    System.Diagnostics.Debug.WriteLine("[DeskIsle] Config root is not a JSON object");
                }
                catch (Exception ex)
                {
                    System.Diagnostics.Debug.WriteLine($"[DeskIsle] Config load failed: {ex.Message}");
                }

                // ── 主文件读不出来（解析失败 / 根不是对象）──
                // 先把这个坏文件**改名留档**：它是「出事那一刻的原样」，
                // 而下面无论走 .bak 恢复还是重建默认配置，都会把它覆盖掉 ——
                // 不先留一份，用户就再也看不到原始内容到底长什么样。
                PreserveCorruptConfig();

                // 再试 .bak：它通常就是「上一次保存前」的版本，能救回来的话用户几乎无感。
                if (File.Exists(_bakPath))
                {
                    try
                    {
                        string bakJson = File.ReadAllText(_bakPath);
                        if (JsonNode.Parse(bakJson) is JsonObject bakObj)
                        {
                            ApplyRaw(bakObj);
                            SettleAfterLoad(forceSave: true);
                            return true;
                        }
                    }
                    catch { }
                }

                // ── 主文件与 .bak 都救不回来 ── 用一份全新配置顶上。
                // 关键：不能就这么放着 —— 之后任意一次 Save() 都会把它静默覆盖。
                // 坏文件已在上面留档（名字带时间戳），出问题可以去 %AppData%\DeskIsle\ 里找回。
                InitDefaultConfig();
                Save();
                return true;
            }
        }

        /// <summary>
        /// 读盘之后的收尾动作，两条路径（主文件 / <c>.bak</c> 救回）共用：
        /// 先把「被另两端放进 <c>settings</c> 的顶层字段」搬回顶层，再登记版本号。
        ///
        /// 迁移是**幂等**的（只登记版本号、不搬运数据），重复执行安全。
        /// 注意调用点仍在 <c>lock (_lock)</c> 内 —— C# 的 lock 是可重入的，
        /// 内部 <c>Save()</c> 再取一次不会死锁。
        /// </summary>
        /// <param name="forceSave">
        /// 无条件落盘一次。<c>.bak</c> 救回时必须为 true ——
        /// 坏文件已被留档改名，磁盘上此刻**根本没有主配置文件**；
        /// 不写回去的话下次启动会走「文件不存在」分支、拿一份全新默认配置顶上，
        /// 用户刚被救回来的配置等于又丢一次。
        /// </param>
        private void SettleAfterLoad(bool forceSave = false)
        {
            bool moved = NormalizeKeyLocations();
            bool migrated = Migrate();
            // 归一后的落点要落盘一次，否则每次启动都要白搬一遍（Migrate 内部已经存过了）
            if (forceSave || (moved && !migrated)) Save();
        }

        /// <summary>
        /// 把一份解析不出来的配置改名留档（不删除）。
        /// 与 <c>history/</c> 快照的区别：快照是**定期滚动**的，可能已经把出事那一刻挤掉；
        /// 这里是对「读都读不出来的坏文件」专门留的原件，只增不减。
        /// </summary>
        private void PreserveCorruptConfig()
        {
            try
            {
                if (!File.Exists(_configPath)) return;
                string target = Path.Combine(_configDir,
                    $"deskisle_config.corrupt-{DateTime.Now:yyyyMMdd-HHmmss}.json");
                File.Move(_configPath, target);
                System.Diagnostics.Debug.WriteLine($"[DeskIsle] 配置无法解析，已留档为 {target}");
            }
            catch (Exception ex)
            {
                System.Diagnostics.Debug.WriteLine($"[DeskIsle] PreserveCorruptConfig failed: {ex.Message}");
            }
        }

        public void Save()
        {
            lock (_lock)
            {
                try
                {
                    _lastSaveTime = DateTime.UtcNow;

                    // 留一份历史快照（内容是**改之前**的磁盘版本）。
                    // 必须在覆写 _configPath 之前调用；内置 60s 闸门，
                    // 所以拖动分区这类高频保存不会刷爆 history/。
                    PushHistorySnapshot();

                    // 同步 Partitions 和 Settings 到 Raw
                    Raw["partitions"] = JsonSerializer.SerializeToNode(Partitions, JsonOptions);
                    Raw["settings"] = JsonSerializer.SerializeToNode(Settings, JsonOptions);

                    if (File.Exists(_configPath))
                    {
                        try { File.Copy(_configPath, _bakPath, true); } catch { }
                    }

                    string tmpPath = _configPath + ".tmp";
                    string json = Raw.ToJsonString(JsonOptions);
                    File.WriteAllText(tmpPath, json);

                    if (File.Exists(_configPath)) File.Delete(_configPath);
                    File.Move(tmpPath, _configPath);

                    Revision++;
                }
                catch (Exception ex)
                {
                    System.Diagnostics.Debug.WriteLine($"[DeskIsle] Config save failed: {ex.Message}");
                }
            }
        }

        public void Update(Action<Config> action)
        {
            lock (_lock)
            {
                action(this);
                Save();
            }
            OnConfigChanged?.Invoke();
        }

        public T GetSetting<T>(string key, T defaultValue)
        {
            if (Settings.TryGetValue(key, out var val))
            {
                if (val is JsonElement elem)
                {
                    try
                    {
                        if (typeof(T) == typeof(bool)) return (T)(object)elem.GetBoolean();
                        if (typeof(T) == typeof(string)) return (T)(object)elem.GetString()!;
                        if (typeof(T) == typeof(int)) return (T)(object)elem.GetInt32();
                        if (typeof(T) == typeof(double)) return (T)(object)elem.GetDouble();
                    }
                    catch { }
                }
                else if (val is T typedVal)
                {
                    return typedVal;
                }
            }
            return defaultValue;
        }

        public void SetSetting<T>(string key, T value)
        {
            Settings[key] = value!;
            Save();
            OnConfigChanged?.Invoke();
        }

        /// <summary>
        /// 解析并**原子提交**：先把 partitions / settings 都解析成功，最后才一次性替换内存状态。
        ///
        /// 为什么必须这样：修复前是「先把 <see cref="Raw"/> 换成新对象、再解析」，
        /// 一旦解析中途抛异常（例如导入 mac / Electron 的配置时 <c>files</c> 形状不合、
        /// 或 <c>screenId</c> 是数字而非字符串），就会停在一个**半成品状态**：
        /// <c>Raw</c> 已是新内容、<c>Partitions</c> 却还是空表。
        /// 此后任何一次 <see cref="Save"/> 都会按老规矩把 <c>Partitions</c> 序列化回 <c>Raw</c>
        /// —— 于是**用户刚导入的分区在磁盘上被空表覆盖**。
        ///
        /// 现在解析失败时内存状态**原样不动**，最坏结果也只是「这次没读进来」，
        /// 磁盘上那份配置仍然完好（另外还有 <c>.bak</c> 与 <c>history/</c> 两重兜底）。
        /// </summary>
        private void ApplyRaw(JsonObject obj)
        {
            var parts = obj["partitions"] is JsonArray partsArray
                ? JsonSerializer.Deserialize<List<PartitionModel>>(partsArray.ToJsonString(), JsonOptions) ?? new List<PartitionModel>()
                : new List<PartitionModel>();

            var settings = obj["settings"] is JsonObject settingsObj
                ? JsonSerializer.Deserialize<Dictionary<string, object>>(settingsObj.ToJsonString(), JsonOptions) ?? new Dictionary<string, object>()
                : new Dictionary<string, object>();

            // ↓ 两个都解析成功了，才开始改内存 —— 上面任何一步抛异常都不会留下半成品
            Raw = obj;
            Partitions = parts;
            Settings = settings;
            Revision++;
        }

        private void InitDefaultConfig()
        {
            // 分区表**留空** —— 与 README「纯粹开箱：不预置任何示例分区，首次运行是完全干净的桌面」
            // 以及 mac / Electron 两端的行为保持一致。
            //
            // 这里曾经预置「映射文件夹 / 今日待办 / 随手便签」三个示例分区（还带示例内容）。
            // 问题在于：新用户打开看到的是三个**不属于自己**的分区，得先逐个删掉才能开始用；
            // 而且三方不一致会让「跨端导入 / 对照行为」时无从判断差异来自示例还是来自配置。
            Partitions = new List<PartitionModel>();

            Settings = new Dictionary<string, object>
            {
                ["snapToEdges"] = true,
                ["hoverPeekCollapsed"] = true,
                ["launchAtLogin"] = false,
                ["globalShortcut"] = "Alt+D",
                ["searchShortcut"] = "Alt+F",
                // 与 mac 基线对齐的新字段：全新安装直接写成最新版结构，
                // 免得「装完第一次跑不迁移、第二次才迁移」这种前后不一致。
                ["alignModeByScreen"] = new Dictionary<string, string>(),
                ["lockedByScreen"] = new Dictionary<string, bool>(),
                ["topBarByScreen"] = new Dictionary<string, bool>()
            };

            Raw = new JsonObject
            {
                ["partitions"] = JsonSerializer.SerializeToNode(Partitions, JsonOptions),
                ["settings"] = JsonSerializer.SerializeToNode(Settings, JsonOptions),
                // schemaVersion / layoutPresets 是**顶层**字段（mac 的规范落点）
                ["schemaVersion"] = CurrentSchemaVersion,
                ["layoutPresets"] = new JsonArray()
            };
        }

        private void StartWatcher()
        {
            try
            {
                // 盯**目录**而不是文件：保存是「写 .tmp → 删原文件 → Move」，
                // 原文件被删掉的那一刻，盯在它上面的 watcher 就已经失效了。
                // 盯目录 + 按路径过滤则不受影响（这是三端一致的结论）。
                _watcher = new FileSystemWatcher(_configDir, "*.json")
                {
                    NotifyFilter = NotifyFilters.LastWrite | NotifyFilters.FileName | NotifyFilters.CreationTime,
                    EnableRaisingEvents = true
                };

                // ⚠️ 三个事件**都必须监听**，只听 Changed 是不够的：
                // 无论本程序还是外部编辑器（VSCode / 记事本…），保存走的都是
                // 「删掉原文件 + 把临时文件挪过来」的原子替换 —— 对文件系统而言这是
                // **新建**一个文件，触发的是 Created / Renamed，而不是 Changed。
                // 只听 Changed 的后果是：外部改配置后程序毫无反应，只能重启才生效
                // （这正是「热重载仅覆盖部分场景」的根因）。
                _watcher.Changed += (_, e) => HandleExternalChange(e.FullPath);
                _watcher.Created += (_, e) => HandleExternalChange(e.FullPath);
                _watcher.Renamed += (_, e) => HandleExternalChange(e.FullPath);
            }
            catch { }
        }

        /// <summary>
        /// 配置文件发生变动时（无论来自本程序还是外部）尝试重读。
        /// </summary>
        private void HandleExternalChange(string path)
        {
            if (!path.Equals(_configPath, StringComparison.OrdinalIgnoreCase)) return;

            // 第 1 道过滤：自己刚写的（时间窗口，挡住绝大多数自触发）。
            if ((DateTime.UtcNow - _lastSaveTime).TotalSeconds < 1.0) return;

            System.Threading.Thread.Sleep(50); // 等写入平息，避免读到写了一半的文件

            // 第 2 道过滤：内容比对。时间窗口终究是个估计值 —— 外部工具若在窗口内
            // 改了文件就会被误吞。比对「磁盘上这一份」与「内存里这一份」是否一致则没有这个问题，
            // 代价只是多读一次文件（配置改动是低频事件，完全付得起）。
            try
            {
                if (File.Exists(_configPath))
                {
                    string diskJson = File.ReadAllText(_configPath);
                    string? mineJson = null;
                    lock (_lock)
                    {
                        mineJson = Raw.ToJsonString(JsonOptions);
                    }
                    if (string.Equals(NormalizeJsonForCompare(diskJson),
                                      NormalizeJsonForCompare(mineJson ?? ""),
                                      StringComparison.Ordinal))
                    {
                        return;   // 内容一致 ⇒ 这次变动不是「有人改了配置」，忽略
                    }
                }
            }
            catch
            {
                // 比对失败不影响主流程：照常往下走，让 Load() 自己兜住
            }

            if (Load())
            {
                void Notify() => OnConfigChanged?.Invoke();
                // watcher 回调在后台线程：派发到 UI 线程，别让订阅者跨线程碰控件。
                if (UiDispatcher != null) UiDispatcher(Notify); else Notify();
            }
        }

        /// <summary>
        /// 把 JSON **规范化**后再比对：忽略空白与缩进差异。
        /// 否则「外部编辑器按自己的风格重排了缩进」会被误判成内容变化，
        /// 于是每次都白白重载一次 —— 表现是分区莫名重建、窗口闪一下。
        /// </summary>
        private static string NormalizeJsonForCompare(string json)
        {
            try
            {
                if (JsonNode.Parse(json) is JsonNode node)
                {
                    return node.ToJsonString();   // 不带缩进的紧凑形式
                }
            }
            catch
            {
                // 解析不了就退回原样比对：此时 Load() 也会走坏文件留档流程，不该在这里掩盖
            }
            return json;
        }
    }
}
