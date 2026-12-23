using System;
using System.Collections.Generic;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace DeskIsle.Models
{
    public class PartitionModel
    {
        [JsonPropertyName("id")]
        public string Id { get; set; } = Guid.NewGuid().ToString();

        [JsonPropertyName("type")]
        public string Type { get; set; } = "portal"; // portal, notes, todo, invoice

        [JsonPropertyName("title")]
        public string Title { get; set; } = string.Empty;

        /// <summary>
        /// 分区所属显示器标识（<see cref="System.Windows.Forms.Screen.DeviceName"/>，如 \\.\DISPLAY1）。
        /// 用于重启后把分区归到正确的显示器分组（按屏对齐 / 按屏显隐）。
        /// 为空表示未知（旧配置），回退到「窗口当前所在显示器」运行时判定。
        /// </summary>
        /// <remarks>
        /// 用 <see cref="FlexibleStringConverter"/> 读取：mac 写的是数字（显示器 ID），
        /// Windows 写的是 <c>\.\DISPLAY1</c>。不加转换器时数字会让整份配置反序列化失败。
        /// </remarks>
        [JsonPropertyName("screenId")]
        [JsonConverter(typeof(FlexibleStringConverter))]
        public string? ScreenId { get; set; }

        /// <summary>
        /// 分区所属显示器的**稳定键**（<see cref="Services.MonitorService.StableKeyOf"/>，
        /// Windows 为 <c>edid:…</c> / mac 为 <c>uuid:…</c>，均跨重启不变）。
        /// <see cref="ScreenId"/> 只保证会话内稳定，重启后可能重排 —— 归属解析**只信本字段**，
        /// <see cref="ScreenId"/> 降级为兼容回退与运行时同步字段（mac v4 同一约定）。
        /// </summary>
        [JsonPropertyName("screenKey")]
        public string? ScreenKey { get; set; }

        /// <summary>
        /// 分区**创建时所在屏**的稳定键（mac v5 引入，用于挡住外接屏刚插上时
        /// 系统挪窗导致的批量误挂）。Windows 端暂不实现回滚逻辑，但必须**原样透传**
        /// —— mac 写入、Windows 读写往返后不能丢，否则回到 mac 就失去这层保护。
        /// </summary>
        [JsonPropertyName("createdScreenKey")]
        public string? CreatedScreenKey { get; set; }

        [JsonPropertyName("x")]
        public double X { get; set; }

        [JsonPropertyName("y")]
        public double Y { get; set; }

        [JsonPropertyName("width")]
        public double Width { get; set; } = 280;

        [JsonPropertyName("height")]
        public double Height { get; set; } = 200;

        [JsonPropertyName("isCollapsed")]
        public bool IsCollapsed { get; set; }

        /// <summary>
        /// 用户**手动固定**过宽度（拖拽缩放 / 设置面板改宽）。
        /// 旧的离散「档位重映射」见到本标记会跳过：哪怕宽度恰好等于黄金值
        /// （364/316…），那也是用户选的，不是档位值。
        /// ⚠️ 新的连续等比换算（<see cref="Services.PhysicalGeometryScale"/>）不认这个标记 ——
        /// 玻璃上的物理尺寸必须保住，用户拖出的宽度也要跟着缩放。
        /// 自适应 / 重置宽度 / 布局预设会把宽度归回标准列宽并解除本标记（mac 同名约定）。
        /// </summary>
        [JsonPropertyName("isCustomWidth")]
        public bool IsCustomWidth { get; set; }

        [JsonPropertyName("isLocked")]
        public bool IsLocked { get; set; }

        /// <summary>
        /// 分区 PIN 的加盐 PBKDF2 哈希 <c>v1$iterations$saltHex$hashHex</c>（隐私遮挡，非加密）。
        /// 可选字段：为空 / 缺失 = 未设密码；不抬 schema 版本，读写两端兼容。
        /// 明文 PIN 只在本机钥匙串 / DPAPI，绝不写这里。
        /// </summary>
        [JsonPropertyName("passcodeHash")]
        public string? PasscodeHash { get; set; }

        [JsonPropertyName("isAlwaysOnTop")]
        public bool IsAlwaysOnTop { get; set; }

        [JsonPropertyName("viewMode")]
        public string ViewMode { get; set; } = "grid"; // grid, list

        [JsonPropertyName("sortBy")]
        public string SortBy { get; set; } = "name"; // name, time, size, type

        [JsonPropertyName("sortOrder")]
        public string SortOrder { get; set; } = "asc"; // asc, desc

        [JsonPropertyName("folderPath")]
        public string? FolderPath { get; set; }

        /// <summary>当前子目录浏览路径（会话持久化，重启后恢复浏览深度）。</summary>
        [JsonPropertyName("currentSubPath")]
        public string? CurrentSubPath { get; set; }

        [JsonPropertyName("noteContent")]
        public string? NoteContent { get; set; }

        [JsonPropertyName("todos")]
        public List<TodoItem> Todos { get; set; } = new();

        [JsonPropertyName("isCompletedCollapsed")]
        public bool IsCompletedCollapsed { get; set; } = true;

        [JsonPropertyName("todoFilterMode")]
        public string TodoFilterMode { get; set; } = "all";

        /// <summary>发票分区自己的目录。创建分区时由应用建立，配置只存路径。</summary>
        [JsonPropertyName("invoices")]
        [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
        public List<InvoiceItem>? Invoices { get; set; }

        [JsonPropertyName("invoiceFilter")]
        [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
        public string? InvoiceFilter { get; set; }

        [JsonPropertyName("invoiceSortBy")]
        [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
        public string? InvoiceSortBy { get; set; }

        [JsonPropertyName("invoiceSortOrder")]
        [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
        public string? InvoiceSortOrder { get; set; }

        /// <summary>「全部」下已报销分组是否折叠。缺省折叠，和待办已完成一致。</summary>
        [JsonPropertyName("isReimbursedCollapsed")]
        public bool IsReimbursedCollapsed { get; set; } = true;

        /// <summary>
        /// 分区级外观（背景色 / 不透明度 / 圆角 / 模糊 / 标题色 / 正文色）。
        /// 三端同一组键，缺省即跟随全局 —— 见 <see cref="PartitionStyle"/> 的说明。
        /// </summary>
        [JsonPropertyName("style")]
        public PartitionStyle? Style { get; set; }

        /// <summary>
        /// 拿一个**可写**的 style 实例（没有就新建一个）。
        /// 面板里到处直接写 `p.Style = ...` 很容易漏判 null，统一走这里。
        /// </summary>
        [JsonIgnore]
        public PartitionStyle EditableStyle => Style ??= new PartitionStyle();

        [JsonExtensionData]
        public Dictionary<string, JsonElement>? ExtraData { get; set; }
    }
}
