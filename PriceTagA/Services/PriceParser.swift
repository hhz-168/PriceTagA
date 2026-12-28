import Foundation

/// OCR 辨識出的一行文字，height 為 bounding box 高度佔圖片高度的比例（字越大通常越是售價）。
struct RecognizedLine: Equatable {
    let text: String
    let height: Double
}

struct PriceCandidate: Identifiable, Equatable {
    let id = UUID()
    let value: Double
    let rawText: String
    let lineText: String
    let score: Double

    static func == (lhs: PriceCandidate, rhs: PriceCandidate) -> Bool {
        lhs.value == rhs.value && lhs.rawText == rhs.rawText && lhs.lineText == rhs.lineText
    }
}

/// 從 OCR 文字行中挑出可能的價格。純規則、不需 AI。
///
/// 判斷分三層，關鍵字只是其中一層，不是必要條件：
/// 1. 通用訊號（任何國家都成立）：字體大小、數字格式（千分位/小數）、金額量級
/// 2. 幣別訊號：依定位判出的幣別，比對該幣別的符號/代碼；
///    無小數幣別（JPY/KRW/VND…）出現小數的數字扣分
/// 3. 語言關鍵字（多國）：含稅/未稅、總計/小計、單位價格、折扣
///
/// 最後所有候選都列出來讓使用者點選，自動選的只是排序第一名。
enum PriceParser {
    static func candidates(
        from lines: [RecognizedLine],
        currencyCode: String? = nil,
        limit: Int = 8
    ) -> [PriceCandidate] {
        var found: [PriceCandidate] = []

        for line in lines {
            let normalized = normalize(line.text)
            for match in numberMatches(in: normalized) {
                guard let rawValue = match.value else { continue }
                let value = rawValue * match.multiplier
                guard value > 0, value < 100_000_000 else { continue }
                // 條碼/電話等長數字串不是價格
                if match.raw.filter(\.isNumber).count >= 12 { continue }
                // 百分比（折扣）不是價格
                if match.followedByPercent { continue }
                // 數量/單位（100g、500ml、3個）與日期（12月）不是價格
                if match.followedByUnitOrDate { continue }

                let score = score(
                    value: value, raw: match.raw, context: normalized,
                    height: line.height, currencyCode: currencyCode
                )
                found.append(PriceCandidate(value: value, rawText: match.raw, lineText: line.text, score: score))
            }
        }

        // 同金額只留最高分的那個
        var bestByValue: [Double: PriceCandidate] = [:]
        for candidate in found {
            if let existing = bestByValue[candidate.value], existing.score >= candidate.score { continue }
            bestByValue[candidate.value] = candidate
        }
        return bestByValue.values.sorted { $0.score > $1.score }.prefix(limit).map { $0 }
    }

    /// 解析使用者手動輸入的金額。decimalPad 的小數點符號依地區可能是逗號：
    /// "12,99" 是 12.99 不是 1299；"1,280.50" 的逗號是千分位。
    static func parseUserAmount(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let normalized: String
        if trimmed.contains(","), trimmed.contains(".") {
            normalized = trimmed.replacingOccurrences(of: ",", with: "")
        } else if trimmed.contains(",") {
            // 單一逗號且後面恰 3 位數視為千分位（1,280），其餘視為小數點（12,99）
            let parts = trimmed.split(separator: ",")
            if parts.count > 2 || (parts.count == 2 && parts[1].count == 3) {
                normalized = trimmed.replacingOccurrences(of: ",", with: "")
            } else {
                normalized = trimmed.replacingOccurrences(of: ",", with: ".")
            }
        } else {
            normalized = trimmed
        }
        guard let value = Double(normalized), value > 0 else { return nil }
        return value
    }

    // MARK: - 評分

    private static func score(
        value: Double, raw: String, context: String, height: Double, currencyCode: String?
    ) -> Double {
        var score = 0.0

        // 通用：字越大越像售價（height 約 0.01~0.3）
        score += min(height, 0.3) * 200
        // 通用：金額量級，太小的數字（稅額、點數）較不像售價
        score += min(log10(value), 6) * 2

        // 幣別符號/代碼
        if let currencyCode {
            let ownTokens = symbolTokens(for: currencyCode) + [currencyCode]
            // HK$/NT$ 等複合符號優先於單獨的 $，避免誤判成美元
            let otherSpecific = allSymbolTokens.filter { $0.count >= 2 && !ownTokens.contains($0) }
            if containsAny(context, otherSpecific), !containsAny(context, ownTokens.filter { $0.count >= 2 }) {
                score -= 15
            } else if containsAny(context, ownTokens) {
                score += 30
            } else if containsAny(context, allSymbolTokens.filter { !ownTokens.contains($0) }) {
                // 出現別的幣別符號（雙幣別標價的另一邊）
                score -= 15
            }
            // 無小數幣別不該有小數金額
            if zeroDecimalCurrencies.contains(currencyCode), value != value.rounded() {
                score -= 30
            }
            // 金額量級是否落在該幣別常見售價範圍（軟性扣分，大額消費仍可被選）
            if let range = typicalLogRange(for: currencyCode) {
                let log = log10(value)
                if log < range.lowerBound { score -= (range.lowerBound - log) * 10 }
                if log > range.upperBound { score -= (log - range.upperBound) * 10 }
            }
        } else if containsAny(context, allSymbolTokens) {
            score += 30
        }

        // 語言關鍵字：含稅/總計優先，未稅/小計/稅額/單位價格扣分
        let taxIncluded = containsAny(context, taxIncludedKeywords)
        if taxIncluded { score += 50 }
        let isSubtotal = containsAny(context, subtotalKeywords)
        // "subtotal" 含 "total"，小計行不給總計加分
        if !isSubtotal, containsAny(context, totalKeywords) { score += 45 }
        if containsAny(context, taxExcludedKeywords) { score -= 25 }
        if isSubtotal { score -= 25 }
        if !taxIncluded, containsAny(context, taxAmountKeywords) { score -= 35 }
        if containsAny(context, unitPriceKeywords) { score -= 45 }
        if containsAny(context, discountKeywords) { score -= 20 }
        if containsAny(context, expiryKeywords), value >= 1900 { score -= 60 }

        return score
    }

    // MARK: - 幣別資料

    private static let zeroDecimalCurrencies: Set<String> = [
        "JPY", "KRW", "VND", "IDR", "TWD", "CLP", "ISK", "HUF",
    ]

    private static func symbolTokens(for code: String) -> [String] {
        switch code {
        case "JPY": return ["¥", "￥", "円"]
        case "CNY": return ["¥", "￥", "元", "人民币"]
        case "TWD": return ["NT$", "NT", "元", "台幣", "新台幣"]
        case "USD": return ["$", "US$"]
        case "EUR": return ["€"]
        case "GBP": return ["£"]
        case "KRW": return ["₩", "원"]
        case "THB": return ["฿", "บาท"]
        case "VND": return ["₫", "đ", "VND"]
        case "HKD": return ["HK$", "港幣"]
        case "SGD": return ["S$"]
        case "AUD": return ["A$"]
        case "CAD": return ["C$"]
        case "NZD": return ["NZ$"]
        case "CHF": return ["CHF", "Fr."]
        case "MYR": return ["RM"]
        case "PHP": return ["₱"]
        case "IDR": return ["Rp"]
        case "INR": return ["₹"]
        case "TRY": return ["₺"]
        case "MOP": return ["MOP$", "澳門幣"]
        case "AED": return ["د.إ", "AED"]
        case "CZK": return ["Kč"]
        case "PLN": return ["zł"]
        default: return [code]
        }
    }

    private static let allSymbolTokens = [
        "¥", "￥", "円", "元", "$", "€", "£", "₩", "원", "฿", "บาท", "₫",
        "HK$", "S$", "A$", "C$", "NZ$", "NT$", "RM", "₱", "Rp", "₹", "₺", "Kč", "zł",
    ]

    /// 常見售價的 log10 範圍（超市到一般消費），只做軟性扣分。
    private static func typicalLogRange(for code: String) -> ClosedRange<Double>? {
        switch code {
        case "JPY": return 1.7...5.3      // 約 50 ~ 200,000
        case "KRW": return 2.7...6.0      // 約 500 ~ 1,000,000
        case "VND", "IDR": return 3.7...7.0
        case "TWD", "THB", "PHP": return 1.0...5.0
        case "USD", "EUR", "GBP", "CHF", "AUD", "CAD", "NZD", "SGD": return 0.0...4.3
        case "CNY", "HKD", "MYR", "MOP": return 0.3...4.7
        default: return nil
        }
    }

    // MARK: - 多國關鍵字

    private static let taxIncludedKeywords = [
        // 日/中/韓/泰/越/印尼
        "税込", "税込み", "含稅", "含税", "세금 포함", "부가세 포함",
        "รวมภาษี", "đã gồm thuế", "bao gồm thuế", "termasuk pajak", "sudah termasuk pajak",
        // 英/德/法/西/義
        "tax included", "incl. tax", "vat included", "price includes tax",
        "inkl. mwst", "inkl. steuer", "tva incluse", "ttc",
        "iva incluido", "impuestos incluidos", "iva inclusa", "gst included",
    ]

    private static let taxExcludedKeywords = [
        "税抜", "税別", "未稅", "未税", "本体価格", "本體價",
        "세금 별도", "부가세 별도", "ไม่รวมภาษี", "chưa gồm thuế", "belum termasuk pajak",
        "tax excluded", "excl. tax", "plus tax", "before tax", "pre-tax",
        "zzgl. mwst", "ohne mwst", "hors taxe", "sin iva", "iva esclusa",
    ]

    private static let totalKeywords = [
        "合計", "總計", "总计", "합계", "รวมทั้งหมด", "tổng cộng", "jumlah total",
        "total", "gesamtbetrag", "montant total", "total a pagar", "totale",
    ]

    private static let subtotalKeywords = [
        "小計", "소계", "zwischensumme", "sous-total", "subtotal",
    ]

    private static let taxAmountKeywords = [
        "消費税額", "消費税", "稅額", "税額", "부가세:", "tax:", "vat:", "mwst:",
    ]

    private static let unitPriceKeywords = [
        "あたり", "単価", "單價", "每100", "每 100", "每公斤", "每磅",
        "100g", "100ml", "단위가격", "100g당", "ราคาต่อหน่วย", "đơn giá",
        "unit price", "per 100", "/100", "per kg", "/kg", "per lb", "/lb",
        "je 100", "pro 100", "par 100", "por 100", "al kg",
    ]

    private static let discountKeywords = [
        "割引", "折扣", "優惠", "할인", "ส่วนลด", "giảm giá",
        "discount", "rabatt", "remise", "descuento", "sconto",
    ]

    private static let expiryKeywords = [
        "賞味期限", "消費期限", "有効期限", "유통기한", "วันหมดอายุ", "hạn sử dụng",
        "expiry", "best before", "mindestens haltbar", "à consommer",
    ]

    // MARK: - 正規化與數字擷取

    private struct NumberMatch {
        let raw: String
        let value: Double?
        let followedByPercent: Bool
        let followedByUnitOrDate: Bool
        /// "45K" 這類千位縮寫（越南/印尼常見）的倍率
        let multiplier: Double
    }

    private static func normalize(_ text: String) -> String {
        var result = ""
        for ch in text {
            if let digit = fullWidthDigit(ch) {
                result.append(digit)
            } else if ch == "，" || ch == "‚" {
                result.append(",")
            } else if ch == "．" || ch == "。" {
                result.append(".")
            } else {
                result.append(ch)
            }
        }
        // 歐式小數：1.299,99 → 1299.99；12,99 → 12.99（逗號後恰 2 位且非千分位）
        result = replace(pattern: #"(\d)\.(\d{3}),(\d{2})(?!\d)"#, in: result, template: "$1$2.$3")
        result = replace(pattern: #"(?<![\d.,])(\d+),(\d{2})(?!\d)"#, in: result, template: "$1.$2")
        return result
    }

    private static func fullWidthDigit(_ ch: Character) -> Character? {
        guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1,
              (0xFF10...0xFF19).contains(scalar.value) else { return nil }
        return Character(UnicodeScalar(scalar.value - 0xFF10 + 0x30)!)
    }

    private static func numberMatches(in text: String) -> [NumberMatch] {
        // 千分位（1,280 / 1 280）或一般數字，可帶 1~2 位小數
        let pattern = #"\d{1,3}(?:[,\s]\d{3})+(?:\.\d{1,2})?|\d+(?:\.\d{1,2})?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let nsText = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: nsText.length)).map { match in
            let raw = nsText.substring(with: match.range)
            let cleaned = raw.replacingOccurrences(of: ",", with: "")
                .replacingOccurrences(of: " ", with: "")
            let afterIndex = match.range.location + match.range.length
            let suffix = afterIndex < nsText.length
                ? nsText.substring(from: afterIndex).lowercased()
                : ""
            let followedByPercent = suffix.hasPrefix("%") || suffix.hasPrefix("％")
            let unitOrDatePrefixes = [
                "g", "ml", "kg", "km", "cm", "mm", "lb", "oz", "l",
                "個", "枚", "本", "袋", "入", "年", "月", "日",
                "개", "팩", "ชิ้น", "cái",
            ]
            let followedByUnitOrDate = unitOrDatePrefixes.contains { suffix.hasPrefix($0) }
            // 45K = 45,000（但 45kg 是重量，已被上面的單位排除）
            let multiplier: Double = (suffix.hasPrefix("k") && !suffix.hasPrefix("kg")) ? 1000 : 1
            return NumberMatch(
                raw: raw,
                value: Double(cleaned),
                followedByPercent: followedByPercent,
                followedByUnitOrDate: followedByUnitOrDate,
                multiplier: multiplier
            )
        }
    }

    /// 短的拉丁關鍵字（如 ttc）用 word boundary 比對，避免誤中其他單字；
    /// 其餘（含 CJK 與符號）用子字串比對。
    private static func containsAny(_ text: String, _ keywords: [String]) -> Bool {
        let lower = text.lowercased()
        return keywords.contains { keyword in
            let key = keyword.lowercased()
            if key.count <= 3, key.allSatisfy({ $0.isASCII && $0.isLetter }) {
                let pattern = "\\b\(NSRegularExpression.escapedPattern(for: key))\\b"
                return lower.range(of: pattern, options: .regularExpression) != nil
            }
            return lower.contains(key)
        }
    }

    private static func replace(pattern: String, in text: String, template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        return regex.stringByReplacingMatches(
            in: text,
            range: NSRange(location: 0, length: (text as NSString).length),
            withTemplate: template
        )
    }
}
