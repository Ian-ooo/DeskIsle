import Foundation

/// 从发票文字里抽出金额、日期、抬头、发票号码。识别结果只是草稿，调用方必须允许手改。
public enum InvoiceFields {
    public struct Draft: Equatable {
        public var title: String
        public var amount: Double?
        public var date: String
        public var number: String

        public init(title: String = "", amount: Double? = nil, date: String = "", number: String = "") {
            self.title = title
            self.amount = amount
            self.date = date
            self.number = number
        }

        public var isEmpty: Bool { title.isEmpty && amount == nil && date.isEmpty && number.isEmpty }
    }

    /// 从纯文本抽取字段。抽不到的项保持空，不编造。
    public static func extract(from raw: String) -> Draft {
        let text = normalize(raw)
        guard !text.isEmpty else { return Draft() }
        return Draft(
            title: extractTitle(text),
            amount: extractAmount(text),
            date: extractDate(text),
            number: extractNumber(text)
        )
    }

    public static func normalize(_ raw: String) -> String {
        var scalars: [UnicodeScalar] = []
        scalars.reserveCapacity(raw.unicodeScalars.count)
        for s in raw.unicodeScalars {
            switch s.value {
            case 0xFF10...0xFF19: // 全角数字
                scalars.append(UnicodeScalar(s.value - 0xFF10 + 0x30)!)
            case 0x00A0, 0x3000:
                scalars.append(" ")
            case 0xFF0E, 0x3002: // ． 。
                scalars.append(".")
            case 0xFF0C:
                scalars.append(",")
            case 0xFFE5:
                scalars.append("¥")
            default:
                scalars.append(s)
            }
        }
        return String(String.UnicodeScalarView(scalars))
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    static func extractAmount(_ text: String) -> Double? {
        // 先匹配带千分位的金额，再匹配完整数字。`[0-9]{1,3}` 若放在前面，
        // `¥2703.00` 会被截成 270，因为后面的小数是可选的。
        let amountPattern = #"([0-9]{1,3}(?:,[0-9]{3})+(?:\.[0-9]{1,2})?|[0-9]+(?:\.[0-9]{1,2})?)"#
        let patterns = [
            #"价税合计\s*[（(]?\s*小写\s*[)）]?\s*[:：]?\s*[¥￥]?\s*"# + amountPattern,
            #"价税合计[^\n]{0,32}[¥￥]\s*"# + amountPattern,
            #"[（(]\s*小写\s*[)）]\s*[:：]?\s*[¥￥]?\s*"# + amountPattern
        ]
        for p in patterns {
            if let n = firstNumber(in: text, pattern: p) { return n }
        }
        // 没有「价税合计」时，取带两位小数的最大货币金额，避开税额通常更小这一常见版式。
        let money = allNumbers(in: text, pattern: #"[¥￥]\s*([0-9]{1,3}(?:,[0-9]{3})+\.[0-9]{2}|[0-9]+\.[0-9]{2})"#)
        return money.max()
    }

    static func extractDate(_ text: String) -> String {
        if let labeled = firstDate(in: text, pattern: #"开票日期\s*[:：]?\s*([0-9]{4}\s*年\s*[0-9]{1,2}\s*月\s*[0-9]{1,2}\s*日|[0-9]{4}[-/.][0-9]{1,2}[-/.][0-9]{1,2})"#) {
            return labeled
        }
        return firstDate(in: text, pattern: #"([0-9]{4}\s*年\s*[0-9]{1,2}\s*月\s*[0-9]{1,2}\s*日|[0-9]{4}[-/.][0-9]{1,2}[-/.][0-9]{1,2})"#) ?? ""
    }

    static func extractTitle(_ text: String) -> String {
        let patterns = [
            #"购买方[\s\S]{0,80}?名\s*称\s*[:：]?\s*([^\n]+)"#,
            #"购\s*买\s*方\s*名\s*称\s*[:：]?\s*([^\n]+)"#,
            // Vision 常把竖排的「购买方」拆成单字，名称仍在后面。
            #"购[\s\S]{0,16}买[\s\S]{0,48}?名\s*称\s*[:：]?\s*([^\n]+)"#,
            #"抬头\s*[:：]?\s*([^\n]+)"#
        ]
        for p in patterns {
            if let raw = firstGroup(in: text, pattern: p) {
                let cleaned = cleanTitle(raw)
                if cleaned.count >= 2 { return cleaned }
            }
        }
        return ""
    }

    /// 同一张发票按发票号码判断。数电票是 20 位号码；纸质票用发票代码加 8 位号码。
    static func extractNumber(_ text: String) -> String {
        let number = firstInvoiceNumber(in: text)
        guard !number.isEmpty else { return "" }
        if number.count >= 20 { return number }
        let code = firstGroup(in: text, pattern: #"发票代码\s*[:：]?\s*([0-9]{10,12})"#) ?? ""
        if code.isEmpty { return number }
        return code + "-" + number
    }

    static func firstInvoiceNumber(in text: String) -> String {
        let labels = ["发票号码", "发票编号", "发票号"]
        for label in labels {
            if let sameLine = firstGroup(in: text, pattern: label + #"\s*[:：]?\s*([0-9]{8,20})"#) {
                return sameLine
            }
        }
        // Vision 常把「发票号码」和数字拆到不同行，中间还可能夹着「开票日期」。
        guard let re = try? NSRegularExpression(pattern: #"发票(?:号码|编号|号)\s*[:：]?"#) else { return "" }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = re.firstMatch(in: text, range: range),
              let labelRange = Range(m.range, in: text) else { return "" }
        let window = String(text[labelRange.upperBound...].prefix(96))
        return firstGroup(in: window, pattern: #"([0-9]{8,20})"#) ?? ""
    }

    public static func normalizeNumber(_ raw: String) -> String {
        raw.replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func cleanTitle(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let stops = ["纳税人识别号", "统一社会信用代码", "地址", "电话", "开户行", "账号", "销售方"]
        for stop in stops {
            if let r = s.range(of: stop) {
                s = String(s[..<r.lowerBound])
            }
        }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " :：,，;；"))
        if s.contains("销售方") { return "" }
        return s
    }

    public static func parseAmount(_ raw: String) -> Double? {
        let cleaned = raw.replacingOccurrences(of: ",", with: "")
        guard let v = Double(cleaned), v >= 0, v < 1_000_000_000 else { return nil }
        return (v * 100).rounded() / 100
    }

    public static func parseDate(_ raw: String) -> String? {
        let compact = raw.replacingOccurrences(of: " ", with: "")
        let patterns = [
            #"([0-9]{4})年([0-9]{1,2})月([0-9]{1,2})日"#,
            #"([0-9]{4})[-/.]([0-9]{1,2})[-/.]([0-9]{1,2})"#
        ]
        for p in patterns {
            guard let re = try? NSRegularExpression(pattern: p) else { continue }
            let range = NSRange(compact.startIndex..., in: compact)
            guard let m = re.firstMatch(in: compact, range: range), m.numberOfRanges == 4,
                  let yR = Range(m.range(at: 1), in: compact),
                  let moR = Range(m.range(at: 2), in: compact),
                  let dR = Range(m.range(at: 3), in: compact),
                  let y = Int(compact[yR]), let mo = Int(compact[moR]), let d = Int(compact[dR])
            else { continue }
            guard (1990...2100).contains(y), (1...12).contains(mo), (1...31).contains(d) else { continue }
            return String(format: "%04d-%02d-%02d", y, mo, d)
        }
        return nil
    }

    static func firstNumber(in text: String, pattern: String) -> Double? {
        guard let g = firstGroup(in: text, pattern: pattern) else { return nil }
        return parseAmount(g)
    }

    static func allNumbers(in text: String, pattern: String) -> [Double] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return re.matches(in: text, range: range).compactMap { m in
            guard m.numberOfRanges >= 2, let r = Range(m.range(at: 1), in: text) else { return nil }
            return parseAmount(String(text[r]))
        }
    }

    static func firstDate(in text: String, pattern: String) -> String? {
        guard let g = firstGroup(in: text, pattern: pattern) else { return nil }
        return parseDate(g)
    }

    static func firstGroup(in text: String, pattern: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = re.firstMatch(in: text, range: range), m.numberOfRanges >= 2,
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }
}
