using System.Collections.Generic;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace DeskIsle.Models
{
    /// <summary>一张已导入发票的分区内记录。原件副本在分区目录，字段可手改。</summary>
    public class InvoiceItem
    {
        [JsonPropertyName("id")]
        public string Id { get; set; } = System.Guid.NewGuid().ToString();

        [JsonPropertyName("fileName")]
        public string FileName { get; set; } = "";

        [JsonPropertyName("contentHash")]
        public string ContentHash { get; set; } = "";

        /// <summary>发票号码。同一张发票按这个字段判断，不按文件内容。</summary>
        [JsonPropertyName("invoiceNumber")]
        public string InvoiceNumber { get; set; } = "";

        /// <summary>抬头。识别失败时留空，列表改显示文件名。</summary>
        [JsonPropertyName("title")]
        public string Title { get; set; } = "";

        [JsonPropertyName("amount")]
        public double? Amount { get; set; }

        /// <summary><c>yyyy-MM-dd</c>。没有日期时留空。</summary>
        [JsonPropertyName("date")]
        public string Date { get; set; } = "";

        [JsonPropertyName("reimbursed")]
        public bool Reimbursed { get; set; }

        /// <summary>识别填过、用户还没保存确认。</summary>
        [JsonPropertyName("recognitionDraft")]
        public bool RecognitionDraft { get; set; }

        [JsonExtensionData]
        public Dictionary<string, JsonElement>? ExtraData { get; set; }
    }
}
