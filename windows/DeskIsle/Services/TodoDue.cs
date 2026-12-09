using System;

namespace DeskIsle.Services
{
    /// <summary>
    /// 待办的可选到期日。存的是日历日 <c>yyyy-MM-dd</c>，不是时刻。
    /// 与 mac <c>TodoDue</c> 同一口径：没写、写空、写坏都当成没有日期。
    /// </summary>
    public static class TodoDue
    {
        public enum Day
        {
            None,
            Overdue,
            Today,
            Tomorrow,
            Later
        }

        public static bool TryParse(string? stored, out DateTime date)
        {
            date = default;
            if (string.IsNullOrEmpty(stored)) return false;
            var parts = stored.Split('-');
            if (parts.Length != 3) return false;
            if (!int.TryParse(parts[0], out int year)
                || !int.TryParse(parts[1], out int month)
                || !int.TryParse(parts[2], out int day))
            {
                return false;
            }
            try
            {
                date = new DateTime(year, month, day);
                return true;
            }
            catch (ArgumentOutOfRangeException)
            {
                return false;
            }
        }

        public static string Store(DateTime date) => date.ToString("yyyy-MM-dd");

        public static Day Classify(string? stored, DateTime? now = null)
        {
            if (!TryParse(stored, out var due)) return Day.None;
            var today = (now ?? DateTime.Now).Date;
            int delta = (due.Date - today).Days;
            if (delta < 0) return Day.Overdue;
            if (delta == 0) return Day.Today;
            if (delta == 1) return Day.Tomorrow;
            return Day.Later;
        }

        public static string? Label(string? stored, DateTime? now = null)
        {
            if (!TryParse(stored, out var due)) return null;
            var today = (now ?? DateTime.Now).Date;
            switch (Classify(stored, today))
            {
                case Day.Today:
                    return "今天";
                case Day.Tomorrow:
                    return "明天";
                case Day.Overdue:
                    int ago = (today - due.Date).Days;
                    return ago == 1 ? "昨天" : $"{due.Month}/{due.Day}";
                case Day.Later:
                    return $"{due.Month}/{due.Day}";
                default:
                    return null;
            }
        }

        /// <summary>「今天」筛选：到期日是今天或已经过期。</summary>
        public static bool IsAttention(string? stored, DateTime? now = null)
        {
            var day = Classify(stored, now);
            return day == Day.Today || day == Day.Overdue;
        }

        public static bool IsOverdue(string? stored, DateTime? now = null)
            => Classify(stored, now) == Day.Overdue;
    }
}
