using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using DeskIsle.Models;

namespace DeskIsle.Services
{
    /// <summary>发票列表的筛选、排序、展示名和本月未报销合计。与 mac InvoiceCatalog 同源。</summary>
    public static class InvoiceCatalog
    {
        public static readonly HashSet<string> AllowedExtensions = new(StringComparer.OrdinalIgnoreCase)
        {
            "pdf", "png", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "bmp", "gif", "webp"
        };

        public static bool IsAllowedFile(string? path)
        {
            if (string.IsNullOrWhiteSpace(path)) return false;
            string ext = Path.GetExtension(path).TrimStart('.');
            return AllowedExtensions.Contains(ext);
        }

        public static string DisplayTitle(string? title, string? fileName)
        {
            string t = (title ?? "").Trim();
            if (t.Length > 0) return t;
            return fileName ?? "";
        }

        public static string FormatAmount(double? amount)
        {
            if (amount == null) return "";
            return "¥" + amount.Value.ToString("#,##0.00", CultureInfo.InvariantCulture);
        }

        public static string DateLabel(string? stored)
        {
            string? parsed = InvoiceFields.ParseDate(stored);
            if (parsed == null) return "";
            string[] parts = parsed.Split('-');
            if (parts.Length != 3) return parsed;
            if (!int.TryParse(parts[1], out int m) || !int.TryParse(parts[2], out int d)) return parsed;
            return m + "月" + d + "日";
        }

        public static bool MatchesFilter(InvoiceItem item, string? mode)
        {
            return mode switch
            {
                "unreimbursed" => !item.Reimbursed,
                "reimbursed" => item.Reimbursed,
                _ => true
            };
        }

        public static bool MatchesQuery(InvoiceItem item, string? query)
        {
            string q = (query ?? "").Trim();
            if (q.Length == 0) return true;
            string hay = string.Join(" ",
                DisplayTitle(item.Title, item.FileName),
                item.FileName ?? "",
                FormatAmount(item.Amount),
                item.Date ?? "",
                item.InvoiceNumber ?? "");
            return hay.IndexOf(q, StringComparison.OrdinalIgnoreCase) >= 0;
        }

        public static List<InvoiceItem> Sorted(IEnumerable<InvoiceItem> items, string? sortBy, string? order)
        {
            bool descending = order != "asc";
            bool byAmount = sortBy == "amount";
            return items.OrderBy(x => x, new InvoiceComparer(byAmount, descending)).ToList();
        }

        public static List<InvoiceItem> Visible(IEnumerable<InvoiceItem>? items, string? filter, string? query,
            string? sortBy, string? order)
        {
            var source = items ?? Array.Empty<InvoiceItem>();
            var filtered = source.Where(i => MatchesFilter(i, filter) && MatchesQuery(i, query));
            return Sorted(filtered, sortBy, order);
        }

        public static double MonthlyUnreimbursedTotal(IEnumerable<InvoiceItem>? items, DateTime? now = null)
        {
            DateTime t = now ?? DateTime.Now;
            double sum = 0;
            foreach (var item in items ?? Array.Empty<InvoiceItem>())
            {
                if (item.Reimbursed) continue;
                if (item.Amount == null) continue;
                string? date = InvoiceFields.ParseDate(item.Date);
                if (date == null) continue;
                string[] parts = date.Split('-');
                if (parts.Length != 3) continue;
                if (!int.TryParse(parts[0], out int y) || !int.TryParse(parts[1], out int m)) continue;
                if (y != t.Year || m != t.Month) continue;
                sum += item.Amount.Value;
            }
            return Math.Round(sum, 2, MidpointRounding.AwayFromZero);
        }

        public static InvoiceItem? Duplicate(string? hash, IEnumerable<InvoiceItem>? items)
        {
            if (string.IsNullOrEmpty(hash) || items == null) return null;
            return items.FirstOrDefault(i => string.Equals(i.ContentHash, hash, StringComparison.OrdinalIgnoreCase));
        }

        /// <summary>同一张发票以发票号码为准。号码为空时不能据此判重。</summary>
        public static InvoiceItem? DuplicateNumber(string? number, IEnumerable<InvoiceItem>? items, string? excludingId = null)
        {
            string needle = InvoiceFields.NormalizeNumber(number);
            if (needle.Length == 0 || items == null) return null;
            return items.FirstOrDefault(i =>
                (string.IsNullOrEmpty(excludingId) || !string.Equals(i.Id, excludingId, StringComparison.Ordinal))
                && string.Equals(InvoiceFields.NormalizeNumber(i.InvoiceNumber), needle, StringComparison.Ordinal));
        }

        sealed class InvoiceComparer : IComparer<InvoiceItem>
        {
            readonly bool _byAmount;
            readonly bool _descending;
            public InvoiceComparer(bool byAmount, bool descending)
            {
                _byAmount = byAmount;
                _descending = descending;
            }

            public int Compare(InvoiceItem? a, InvoiceItem? b)
            {
                if (a == null && b == null) return 0;
                if (a == null) return 1;
                if (b == null) return -1;
                int primary = _byAmount ? CompareAmount(a, b) : CompareDate(a, b);
                if (primary != 0) return primary;
                return string.Compare(a.FileName, b.FileName, StringComparison.OrdinalIgnoreCase);
            }

            int CompareAmount(InvoiceItem a, InvoiceItem b)
            {
                bool aOk = a.Amount != null;
                bool bOk = b.Amount != null;
                if (aOk && bOk)
                {
                    int c = a.Amount!.Value.CompareTo(b.Amount!.Value);
                    return _descending ? -c : c;
                }
                if (aOk) return -1;
                if (bOk) return 1;
                return 0;
            }

            int CompareDate(InvoiceItem a, InvoiceItem b)
            {
                string? ad = InvoiceFields.ParseDate(a.Date);
                string? bd = InvoiceFields.ParseDate(b.Date);
                bool aOk = ad != null;
                bool bOk = bd != null;
                if (aOk && bOk)
                {
                    int c = string.CompareOrdinal(ad, bd);
                    return _descending ? -c : c;
                }
                if (aOk) return -1;
                if (bOk) return 1;
                return 0;
            }
        }
    }
}
