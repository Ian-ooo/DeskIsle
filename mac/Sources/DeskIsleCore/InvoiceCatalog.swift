import Foundation

/// 发票列表的筛选、排序、展示名和本月未报销合计。不碰窗口，也不改原件。
public enum InvoiceCatalog {
    public static let allowedExtensions: Set<String> = [
        "pdf", "png", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "bmp", "gif", "webp"
    ]

    public static func isAllowedFile(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        return allowedExtensions.contains(ext)
    }

    public static func displayTitle(title: String?, fileName: String) -> String {
        let t = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { return t }
        return fileName
    }

    public static func amountValue(_ raw: Any?) -> Double? {
        if raw == nil || raw is NSNull { return nil }
        if let d = raw as? Double { return d }
        if let i = raw as? Int { return Double(i) }
        if let n = raw as? NSNumber { return n.doubleValue }
        if let s = raw as? String { return InvoiceFields.parseAmount(s) }
        return nil
    }

    public static func formatAmount(_ amount: Double?) -> String {
        guard let amount else { return "" }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        f.groupingSeparator = ","
        f.usesGroupingSeparator = true
        return "¥" + (f.string(from: NSNumber(value: amount)) ?? String(format: "%.2f", amount))
    }

    public static func dateLabel(_ stored: String?) -> String {
        guard let stored, let parsed = InvoiceFields.parseDate(stored) else { return "" }
        let parts = parsed.split(separator: "-")
        guard parts.count == 3, let m = Int(parts[1]), let d = Int(parts[2]) else { return parsed }
        return "\(m)月\(d)日"
    }

    /// JSON 里的报销标记可能是 Bool，也可能是 0/1。两种都认，避免列表分组和行样式各读各的。
    public static func isReimbursed(_ item: [String: Any]) -> Bool {
        if let value = item["reimbursed"] as? Bool { return value }
        if let number = item["reimbursed"] as? NSNumber { return number.boolValue }
        if let number = item["reimbursed"] as? Int { return number != 0 }
        if let text = item["reimbursed"] as? String {
            return ["1", "true", "yes"].contains(text.lowercased())
        }
        return false
    }

    public static func matchesFilter(_ item: [String: Any], mode: String) -> Bool {
        let reimbursed = isReimbursed(item)
        switch mode {
        case "unreimbursed": return !reimbursed
        case "reimbursed": return reimbursed
        default: return true
        }
    }

    public static func matchesQuery(_ item: [String: Any], query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return true }
        let fileName = (item["fileName"] as? String) ?? ""
        let title = displayTitle(title: item["title"] as? String, fileName: fileName)
        let amount = formatAmount(amountValue(item["amount"]))
        let date = (item["date"] as? String) ?? ""
        let number = (item["invoiceNumber"] as? String) ?? ""
        let hay = [title, fileName, amount, date, number].joined(separator: " ")
        return hay.localizedCaseInsensitiveContains(q)
    }

    /// 缺日期 / 缺金额的条目排在有值的后面，避免空值插到最前。
    public static func sorted(_ items: [[String: Any]], by sortBy: String, order: String) -> [[String: Any]] {
        let descending = order != "asc"
        return items.sorted { a, b in
            if sortBy == "amount" {
                let av = amountValue(a["amount"])
                let bv = amountValue(b["amount"])
                switch (av, bv) {
                case let (x?, y?):
                    if x != y { return descending ? x > y : x < y }
                case (_?, nil): return true
                case (nil, _?): return false
                default: break
                }
            } else {
                let ad = (a["date"] as? String) ?? ""
                let bd = (b["date"] as? String) ?? ""
                let aOK = InvoiceFields.parseDate(ad) != nil
                let bOK = InvoiceFields.parseDate(bd) != nil
                switch (aOK, bOK) {
                case (true, true):
                    if ad != bd { return descending ? ad > bd : ad < bd }
                case (true, false): return true
                case (false, true): return false
                default: break
                }
            }
            let an = (a["fileName"] as? String) ?? ""
            let bn = (b["fileName"] as? String) ?? ""
            return an.localizedStandardCompare(bn) == .orderedAscending
        }
    }

    public static func visible(_ items: [[String: Any]], filter: String, query: String,
                               sortBy: String, order: String) -> [[String: Any]] {
        let filtered = items.filter { matchesFilter($0, mode: filter) && matchesQuery($0, query: query) }
        return sorted(filtered, by: sortBy, order: order)
    }

    /// 当前自然月、未报销、且金额和日期都齐全的合计。
    public static func monthlyUnreimbursedTotal(_ items: [[String: Any]], now: Date = Date(),
                                                calendar: Calendar = Calendar.current) -> Double {
        let year = calendar.component(.year, from: now)
        let month = calendar.component(.month, from: now)
        var sum = 0.0
        for item in items {
            if isReimbursed(item) { continue }
            guard let amount = amountValue(item["amount"]) else { continue }
            guard let date = InvoiceFields.parseDate((item["date"] as? String) ?? "") else { continue }
            let parts = date.split(separator: "-")
            guard parts.count == 3, Int(parts[0]) == year, Int(parts[1]) == month else { continue }
            sum += amount
        }
        return (sum * 100).rounded() / 100
    }

    public static func duplicate(of hash: String, in items: [[String: Any]]) -> [String: Any]? {
        guard !hash.isEmpty else { return nil }
        return items.first { ($0["contentHash"] as? String) == hash }
    }

    /// 同一张发票以发票号码为准。号码为空时不能据此判重。
    public static func duplicate(ofNumber number: String, in items: [[String: Any]],
                                 excludingID: String = "") -> [String: Any]? {
        let needle = InvoiceFields.normalizeNumber(number)
        guard !needle.isEmpty else { return nil }
        return items.first { item in
            if !excludingID.isEmpty, (item["id"] as? String) == excludingID { return false }
            return InvoiceFields.normalizeNumber((item["invoiceNumber"] as? String) ?? "") == needle
        }
    }
}
