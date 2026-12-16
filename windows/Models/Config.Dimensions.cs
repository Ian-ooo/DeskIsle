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
        // ── 与 mac 基线对齐的配置维度 ────────────────────────────────────────

        /// <summary>当前配置结构版本。与 mac 相同，现在这份字段集合就是第一版。</summary>
        public const int CurrentSchemaVersion = 1;

        /// <summary>顶层 <c>schemaVersion</c>。缺字段时为 0。</summary>
        public int SchemaVersion => NodeInt(TopNode("schemaVersion")) ?? 0;

        /// <summary>
        /// 全局搜索热键 —— 与显隐热键 <see cref="GlobalHotkey"/> **独立注册**，
        /// 改一个不会把另一个顶掉（与 mac 端 id=1 / id=2 的分派方式对应）。
        /// 键名 <c>searchShortcut</c>。
        /// </summary>
        public string SearchHotkey => GetSetting("searchShortcut", "Alt+F");

        /// <summary>把顶层版本号写成当前版本。返回是否改过（调用方据此落盘）。</summary>
        public bool Migrate()
        {
            if (SchemaVersion == CurrentSchemaVersion) return false;
            Raw["schemaVersion"] = CurrentSchemaVersion;
            Settings.Remove("schemaVersion");
            Save();
            return true;
        }

        /// <summary>
        /// 把「被另两端放进 <c>settings</c> 的顶层字段」搬回顶层，统一规范落点。
        ///
        /// <c>layoutPresets</c> 只认顶层。若 settings 里还有一份，丢掉。
        /// 同时删掉已经退出的 settings 键。
        ///
        /// **幂等**：搬完就把 <c>settings</c> 里那份删掉，再跑一次什么都不做。
        /// 返回是否发生了改动（调用方据此决定是否立刻落盘一次）。
        /// </summary>
        private bool NormalizeKeyLocations()
        {
            bool changed = false;

            foreach (var key in new[] { "layoutPresets" })
            {
                bool inTop = Raw.ContainsKey(key);
                bool inSettings = Settings.ContainsKey(key);

                if (!inTop && inSettings)
                {
                    Raw[key] = ToNode(Settings[key]);       // 顶层还没有 → 搬上去
                    Settings.Remove(key);
                    changed = true;
                }
                else if (inTop && inSettings)
                {
                    Settings.Remove(key);                   // 顶层已有权威值 → 丢掉 settings 里的副本
                    changed = true;
                }
            }

            foreach (var key in RetiredSettingKeys)
            {
                if (Settings.Remove(key)) changed = true;
            }

            return changed;
        }

        /// <summary>读顶层字段；不存在返回 null。</summary>
        private JsonNode? TopNode(string key)
            => Raw.TryGetPropertyValue(key, out var node) ? node : null;

        /// <summary>把 JsonNode 宽松地读成整数：数字（含小数）与字符串数字都认。</summary>
        private static int? NodeInt(JsonNode? node)
        {
            if (node is not JsonValue value) return null;
            if (value.TryGetValue(out int i)) return i;
            if (value.TryGetValue(out double d)) return (int)d;
            if (value.TryGetValue(out string? s) && int.TryParse(s, NumberStyles.Integer, CultureInfo.InvariantCulture, out var p))
            {
                return p;
            }
            return null;
        }

        /// <summary>把 <c>settings</c> 里那个「解析出来是 JsonElement」的值转成可写回 <see cref="Raw"/> 的 JsonNode。</summary>
        private static JsonNode? ToNode(object? value)
        {
            switch (value)
            {
                case null:
                    return null;
                case JsonNode node:
                    return node.DeepClone();
                case JsonElement element:
                    return element.ValueKind is JsonValueKind.Undefined or JsonValueKind.Null
                        ? null
                        : JsonNode.Parse(element.GetRawText());
                default:
                    return JsonSerializer.SerializeToNode(value, JsonOptions);
            }
        }

        /// <summary>已经退出的 settings 键。加载时删掉，读写只认规范键。</summary>
        private static readonly string[] RetiredSettingKeys =
        {
            "edgeSnapping", "hoverPreview", "globalHotkey", "searchHotkey",
            "isLayoutLocked", "showTopBar", "alignMode"
        };

        /// <summary>
        /// 读取布局预设列表。解析失败一律返回空表 ——
        /// 一条脏数据不该让整个预设列表消失（更不该让程序起不来）。
        /// 规范落点是**顶层** <c>raw["layoutPresets"]</c>，同时兼容旧的 <c>settings</c> 落点。
        /// </summary>
        public List<LayoutPreset> GetLayoutPresets()
        {
            if (TopNode("layoutPresets") is JsonArray topArray)
            {
                return DeserializePresets(topArray.ToJsonString());
            }

            if (Settings.TryGetValue("layoutPresets", out var val))
            {
                if (val is JsonElement e && e.ValueKind == JsonValueKind.Array)
                {
                    return DeserializePresets(e.GetRawText());
                }
                if (val is List<LayoutPreset> list) return new List<LayoutPreset>(list);
            }
            return new List<LayoutPreset>();
        }

        private static List<LayoutPreset> DeserializePresets(string json)
        {
            try
            {
                return JsonSerializer.Deserialize<List<LayoutPreset>>(json, JsonOptions) ?? new List<LayoutPreset>();
            }
            catch
            {
                return new List<LayoutPreset>();
            }
        }

        public void SetLayoutPresets(List<LayoutPreset> presets)
        {
            // 规范落点只写顶层；settings 里那份一律删掉，避免同一个东西存两份、互相矛盾
            Raw["layoutPresets"] = JsonSerializer.SerializeToNode(presets, JsonOptions) ?? new JsonArray();
            Settings.Remove("layoutPresets");
            Save();
            OnConfigChanged?.Invoke();
        }

    }
}
