import Foundation

/// 待办的可选到期日。存的是日历日 `yyyy-MM-dd`，不是时刻。
///
/// 没写、写空、写坏都当成「没有日期」：筛选和徽章都不把它算进今天或过期。
public enum TodoDue {

    /// 到期日按**公历**解释：Windows 端用公历 `DateTime`，两端必须同一口径。
    /// 不能用 `.current` —— 佛历等区域设置下，同一份 `2026-12-08` 会被解析成另一个年代。
    public static let gregorianCalendar = Calendar(identifier: .gregorian)

    public enum Day: Equatable {
        case none
        case overdue
        case today
        case tomorrow
        case later
    }

    /// 解析落盘字符串。`2026-02-31` 这类溢出日期返回 nil，避免被日历悄悄进位。
    public static func parse(_ stored: String?, calendar: Calendar = TodoDue.gregorianCalendar) -> Date? {
        guard let stored else { return nil }
        let parts = stored.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        guard let date = calendar.date(from: comps) else { return nil }
        let back = calendar.dateComponents([.year, .month, .day], from: date)
        guard back.year == year, back.month == month, back.day == day else { return nil }
        return calendar.startOfDay(for: date)
    }

    public static func store(_ date: Date, calendar: Calendar = TodoDue.gregorianCalendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public static func day(stored: String?, now: Date = Date(), calendar: Calendar = TodoDue.gregorianCalendar) -> Day {
        guard let due = parse(stored, calendar: calendar) else { return .none }
        let today = calendar.startOfDay(for: now)
        let delta = calendar.dateComponents([.day], from: today, to: due).day ?? 0
        if delta < 0 { return .overdue }
        if delta == 0 { return .today }
        if delta == 1 { return .tomorrow }
        return .later
    }

    /// 行上显示的短标签。没有合法日期时返回 nil。
    public static func label(stored: String?, now: Date = Date(), calendar: Calendar = TodoDue.gregorianCalendar) -> String? {
        guard parse(stored, calendar: calendar) != nil else { return nil }
        switch day(stored: stored, now: now, calendar: calendar) {
        case .none:
            return nil
        case .today:
            return "今天"
        case .tomorrow:
            return "明天"
        case .overdue:
            guard let due = parse(stored, calendar: calendar) else { return nil }
            let today = calendar.startOfDay(for: now)
            let ago = calendar.dateComponents([.day], from: due, to: today).day ?? 0
            if ago == 1 { return "昨天" }
            return monthDay(due, calendar: calendar)
        case .later:
            guard let due = parse(stored, calendar: calendar) else { return nil }
            return monthDay(due, calendar: calendar)
        }
    }

    /// 「今天」筛选：到期日是今天或已经过期。没写日期的不算。
    public static func isAttention(_ stored: String?, now: Date = Date(), calendar: Calendar = TodoDue.gregorianCalendar) -> Bool {
        switch day(stored: stored, now: now, calendar: calendar) {
        case .today, .overdue: return true
        case .none, .tomorrow, .later: return false
        }
    }

    public static func isOverdue(_ stored: String?, now: Date = Date(), calendar: Calendar = TodoDue.gregorianCalendar) -> Bool {
        day(stored: stored, now: now, calendar: calendar) == .overdue
    }

    private static func monthDay(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.month, .day], from: date)
        return "\(c.month ?? 0)/\(c.day ?? 0)"
    }
}
