using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace DeskIsle.Services
{
    /// <summary>
    /// 从发票文字里抽出金额、日期、抬头。识别结果只是草稿，调用方必须允许手改。
    /// 规则与 mac <c>DeskIsleCore.InvoiceFields</c> 同源。
    /// </summary>
    public static class InvoiceFields
    {
        public sealed class Draft
        {
            public string Title { get; set; } = "";
            public double? Amount { get; set; }
            public string Date { get; set; } = "";
            public bool IsEmpty => string.IsNullOrEmpty(Title) && Amount == null && string.IsNullOrEmpty(Date);
        }

        public static Draft Extract(string? raw)
        {
            string text = Normalize(raw);
            if (string.IsNullOrEmpty(text)) return new Draft();
            return new Draft
            {
                Title = ExtractTitle(text),
                Amount = ExtractAmount(text),
                Date = ExtractDate(text)
            };
        }

        public static string Normalize(string? raw)
        {
            if (string.IsNullOrEmpty(raw)) return "";
            var sb = new StringBuilder(raw.Length);
            foreach (char c in raw)
            {
                if (c >= '０' && c <= '９') sb.Append((char)(c - '０' + '0'));
                else if (c == '\u00A0' || c == '\u3000') sb.Append(' ');
                else if (c == '\uFF0E' || c == '\u3002') sb.Append('.');
                else if (c == '\uFF0C') sb.Append(',');
                else if (c == '\uFFE5') sb.Append('¥');
                else sb.Append(c);
            }
            return sb.ToString().Replace("\r\n", "\n").Replace("\r", "\n");
        }

        internal static double? ExtractAmount(string text)
        {
            // 先匹配带千分位的金额，再匹配完整数字。`[0-9]{1,3}` 若放在前面，
            // `¥2703.00` 会被截成 270，因为后面的小数是可选的。
            const string money = @"([0-9]{1,3}(?:,[0-9]{3})+(?:\.[0-9]{1,2})?|[0-9]+(?:\.[0-9]{1,2})?)";
            string[] patterns =
            {
                @"价税合计\s*[（(]?\s*小写\s*[)）]?\s*[:：]?\s*[¥￥]?\s*" + money,
                @"价税合计[^\n]{0,32}[¥￥]\s*" + money,
                @"[（(]\s*小写\s*[)）]\s*[:：]?\s*[¥￥]?\s*" + money
            };
            foreach (string p in patterns)
            {
                double? n = FirstNumber(text, p);
                if (n != null) return n;
            }

            double? max = null;
            foreach (Match m in Regex.Matches(text, @"[¥￥]\s*([0-9]{1,3}(?:,[0-9]{3})+\.[0-9]{2}|[0-9]+\.[0-9]{2})"))
            {
                double? n = ParseAmount(m.Groups[1].Value);
                if (n != null && (max == null || n > max)) max = n;
            }
            return max;
        }

        internal static string ExtractDate(string text)
        {
            string? labeled = FirstDate(text, @"开票日期\s*[:：]?\s*([0-9]{4}\s*年\s*[0-9]{1,2}\s*月\s*[0-9]{1,2}\s*日|[0-9]{4}[-/.][0-9]{1,2}[-/.][0-9]{1,2})");
            if (!string.IsNullOrEmpty(labeled)) return labeled!;
            return FirstDate(text, @"([0-9]{4}\s*年\s*[0-9]{1,2}\s*月\s*[0-9]{1,2}\s*日|[0-9]{4}[-/.][0-9]{1,2}[-/.][0-9]{1,2})") ?? "";
        }

        internal static string ExtractTitle(string text)
        {
            string[] patterns =
            {
                @"购买方[\s\S]{0,80}?名\s*称\s*[:：]?\s*([^\n]+)",
                @"购\s*买\s*方\s*名\s*称\s*[:：]?\s*([^\n]+)",
                // Vision / OCR 常把竖排的「购买方」拆成单字，名称仍在后面。
                @"购[\s\S]{0,16}买[\s\S]{0,48}?名\s*称\s*[:：]?\s*([^\n]+)",
                @"抬头\s*[:：]?\s*([^\n]+)"
            };
            foreach (string p in patterns)
            {
                Match m = Regex.Match(text, p);
                if (!m.Success) continue;
                string cleaned = CleanTitle(m.Groups[1].Value);
                if (cleaned.Length >= 2) return cleaned;
            }
            return "";
        }

        internal static string CleanTitle(string raw)
        {
            string s = (raw ?? "").Trim();
            string[] stops = { "纳税人识别号", "统一社会信用代码", "地址", "电话", "开户行", "账号", "销售方" };
            foreach (string stop in stops)
            {
                int i = s.IndexOf(stop, StringComparison.Ordinal);
                if (i >= 0) s = s.Substring(0, i);
            }
            s = s.Trim(' ', ':', '：', ',', '，', ';', '；');
            if (s.Contains("销售方")) return "";
            return s;
        }

        public static double? ParseAmount(string? raw)
        {
            if (string.IsNullOrWhiteSpace(raw)) return null;
            string cleaned = raw.Replace(",", "").Trim();
            if (!double.TryParse(cleaned, NumberStyles.Float, CultureInfo.InvariantCulture, out double v)) return null;
            if (v < 0 || v >= 1_000_000_000) return null;
            return Math.Round(v, 2, MidpointRounding.AwayFromZero);
        }

        public static string? ParseDate(string? raw)
        {
            if (string.IsNullOrWhiteSpace(raw)) return null;
            string compact = raw.Replace(" ", "");
            string[] patterns =
            {
                @"([0-9]{4})年([0-9]{1,2})月([0-9]{1,2})日",
                @"([0-9]{4})[-/.]([0-9]{1,2})[-/.]([0-9]{1,2})"
            };
            foreach (string p in patterns)
            {
                Match m = Regex.Match(compact, p);
                if (!m.Success) continue;
                if (!int.TryParse(m.Groups[1].Value, out int y)) continue;
                if (!int.TryParse(m.Groups[2].Value, out int mo)) continue;
                if (!int.TryParse(m.Groups[3].Value, out int d)) continue;
                if (y < 1990 || y > 2100 || mo < 1 || mo > 12 || d < 1 || d > 31) continue;
                return string.Format(CultureInfo.InvariantCulture, "{0:0000}-{1:00}-{2:00}", y, mo, d);
            }
            return null;
        }

        static double? FirstNumber(string text, string pattern)
        {
            Match m = Regex.Match(text, pattern);
            return m.Success ? ParseAmount(m.Groups[1].Value) : null;
        }

        static string? FirstDate(string text, string pattern)
        {
            Match m = Regex.Match(text, pattern);
            return m.Success ? ParseDate(m.Groups[1].Value) : null;
        }
    }
}
