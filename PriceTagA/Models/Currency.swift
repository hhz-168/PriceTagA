import Foundation

struct CurrencyInfo: Identifiable, Hashable {
    let code: String
    let nameZh: String
    let symbol: String
    let fractionDigits: Int

    var id: String { code }

    /// 依系統語言顯示幣別名稱（nameZh 為繁中備援）
    var localizedName: String {
        Locale.current.localizedString(forCurrencyCode: code) ?? nameZh
    }

    /// 常見旅遊幣別。匯率 API 支援 160+ 種，這裡只列選單常用的；
    /// 定位判出的幣別不在清單內時，仍可顯示與換算（見 info(for:)）。
    static let common: [CurrencyInfo] = [
        .init(code: "TWD", nameZh: "新台幣", symbol: "NT$", fractionDigits: 0),
        .init(code: "JPY", nameZh: "日圓", symbol: "¥", fractionDigits: 0),
        .init(code: "USD", nameZh: "美元", symbol: "$", fractionDigits: 2),
        .init(code: "EUR", nameZh: "歐元", symbol: "€", fractionDigits: 2),
        .init(code: "CNY", nameZh: "人民幣", symbol: "¥", fractionDigits: 2),
        .init(code: "HKD", nameZh: "港幣", symbol: "HK$", fractionDigits: 2),
        .init(code: "KRW", nameZh: "韓元", symbol: "₩", fractionDigits: 0),
        .init(code: "THB", nameZh: "泰銖", symbol: "฿", fractionDigits: 2),
        .init(code: "VND", nameZh: "越南盾", symbol: "₫", fractionDigits: 0),
        .init(code: "SGD", nameZh: "新加坡幣", symbol: "S$", fractionDigits: 2),
        .init(code: "MYR", nameZh: "馬來西亞令吉", symbol: "RM", fractionDigits: 2),
        .init(code: "PHP", nameZh: "菲律賓披索", symbol: "₱", fractionDigits: 2),
        .init(code: "IDR", nameZh: "印尼盾", symbol: "Rp", fractionDigits: 0),
        .init(code: "AUD", nameZh: "澳幣", symbol: "A$", fractionDigits: 2),
        .init(code: "GBP", nameZh: "英鎊", symbol: "£", fractionDigits: 2),
        .init(code: "CHF", nameZh: "瑞士法郎", symbol: "CHF", fractionDigits: 2),
        .init(code: "CAD", nameZh: "加拿大幣", symbol: "C$", fractionDigits: 2),
        .init(code: "NZD", nameZh: "紐西蘭幣", symbol: "NZ$", fractionDigits: 2),
        .init(code: "MOP", nameZh: "澳門幣", symbol: "MOP$", fractionDigits: 2),
        .init(code: "AED", nameZh: "阿聯酋迪拉姆", symbol: "د.إ", fractionDigits: 2),
        .init(code: "INR", nameZh: "印度盧比", symbol: "₹", fractionDigits: 2),
        .init(code: "TRY", nameZh: "土耳其里拉", symbol: "₺", fractionDigits: 2),
        .init(code: "CZK", nameZh: "捷克克朗", symbol: "Kč", fractionDigits: 2),
        .init(code: "PLN", nameZh: "波蘭茲羅提", symbol: "zł", fractionDigits: 2),
    ]

    static func info(for code: String) -> CurrencyInfo {
        if let found = common.first(where: { $0.code == code }) { return found }
        // 不在常用清單：用系統 locale 給名稱與小數位數，符號退回代碼本身
        let locale = Locale.current
        let name = locale.localizedString(forCurrencyCode: code) ?? code
        let digits = NumberFormatter().currencyFractionDigits(for: code)
        return CurrencyInfo(code: code, nameZh: name, symbol: code, fractionDigits: digits)
    }

    /// ISO 3166-1 alpha-2 國家碼 → 幣別代碼。
    /// 先查手寫覆寫（locale 推導不可靠的地區），其餘交給系統 locale。
    static func currencyCode(forCountryCode countryCode: String) -> String? {
        let overrides: [String: String] = [
            "TW": "TWD", "JP": "JPY", "US": "USD", "CN": "CNY", "HK": "HKD",
            "MO": "MOP", "KR": "KRW", "GB": "GBP", "CH": "CHF", "AU": "AUD",
            "NZ": "NZD", "CA": "CAD", "SG": "SGD", "MY": "MYR", "TH": "THB",
            "VN": "VND", "PH": "PHP", "ID": "IDR", "AE": "AED", "IN": "INR",
            "TR": "TRY", "CZ": "CZK", "PL": "PLN", "UK": "GBP",
            // 歐元區主要國家（locale 也推得出來，寫死更穩）
            "DE": "EUR", "FR": "EUR", "IT": "EUR", "ES": "EUR", "NL": "EUR",
            "BE": "EUR", "AT": "EUR", "PT": "EUR", "IE": "EUR", "FI": "EUR",
            "GR": "EUR", "LU": "EUR",
        ]
        if let code = overrides[countryCode] { return code }
        return Locale(identifier: "en_\(countryCode)").currency?.identifier
    }

    func formatted(_ amount: Double) -> String {
        // 無小數幣別的小額換算（如 ¥1 ≈ NT$0.2）不能顯示成 NT$ 0
        let digits = (fractionDigits == 0 && amount > 0 && amount < 10) ? 2 : fractionDigits
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = digits
        formatter.maximumFractionDigits = digits
        let number = formatter.string(from: NSNumber(value: amount)) ?? "\(amount)"
        return "\(symbol) \(number)"
    }
}

private extension NumberFormatter {
    func currencyFractionDigits(for code: String) -> Int {
        let zeroDecimal: Set<String> = ["JPY", "KRW", "VND", "IDR", "TWD", "CLP", "ISK", "HUF"]
        return zeroDecimal.contains(code) ? 0 : 2
    }
}
