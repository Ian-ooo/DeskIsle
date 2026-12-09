using System;
using System.Text.Json.Serialization;
using DeskIsle.Services;

namespace DeskIsle.Models
{
    public class TodoItem
    {
        [JsonPropertyName("id")]
        public string Id { get; set; } = Guid.NewGuid().ToString();

        [JsonPropertyName("text")]
        public string Text { get; set; } = string.Empty;

        [JsonPropertyName("completed")]
        public bool Completed { get; set; }

        [JsonPropertyName("priority")]
        public string Priority { get; set; } = "medium"; // high, medium, low

        /// <summary><c>yyyy-MM-dd</c>。没有这个键的旧条目就是没日期。</summary>
        [JsonPropertyName("due")]
        public string? Due { get; set; }

        [JsonIgnore]
        public string DueLabel => TodoDue.Label(Due) ?? "";

        [JsonIgnore]
        public bool HasDue => TodoDue.TryParse(Due, out _);

        /// <summary>行上日期标签的颜色。已完成一律灰，避免过期红还压在划掉的条目上。</summary>
        [JsonIgnore]
        public string DueColor
        {
            get
            {
                if (Completed) return "#888888";
                return TodoDue.Classify(Due) switch
                {
                    TodoDue.Day.Overdue => "#EF4444",
                    TodoDue.Day.Today => "#F59E0B",
                    _ => "#999999"
                };
            }
        }

        [JsonIgnore]
        public string PriorityColor => Priority switch
        {
            "high" => "#EF4444",   // 红 (high)
            "medium" => "#F59E0B", // 橙 (medium)
            _ => "#888888"         // 灰 (low, 与 mac 端 secondary 统一)
        };
    }
}
