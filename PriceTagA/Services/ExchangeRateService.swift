import Foundation

/// 一份匯率快照：rates 為「1 USD = rates[code] 該幣別」。
struct RateSnapshot: Codable, Equatable {
    var rates: [String: Double]
    /// 本機抓取時間（8 小時快取以此判斷）
    var fetchedAt: Date
    /// 資料來源的資料時間（免費來源每日更新一次）
    var providerUpdatedAt: Date?
    var sourceName: String

    static let cacheLifetime: TimeInterval = 8 * 60 * 60

    func isStale(now: Date = Date()) -> Bool {
        // 系統時間被改到過去時，fetchedAt 會落在未來，不能因此永遠不更新
        if fetchedAt.timeIntervalSince(now) > 3600 { return true }
        return now.timeIntervalSince(fetchedAt) >= Self.cacheLifetime
    }

    var nextRefreshDate: Date { fetchedAt.addingTimeInterval(Self.cacheLifetime) }

    func convert(amount: Double, from: String, to: String) -> Double? {
        if from == to { return amount }
        guard let fromRate = rates[from], let toRate = rates[to],
              fromRate > 0, toRate > 0 else { return nil }
        return amount / fromRate * toRate
    }

    /// 1 單位 from 幣別 = 多少 to 幣別
    func unitRate(from: String, to: String) -> Double? {
        convert(amount: 1, from: from, to: to)
    }
}

/// 匯率服務：免費、免 key 來源，8 小時內不重抓。
/// 主來源 open.er-api.com（每日更新、含 TWD，條款要求標示來源）；
/// 失敗時退到 fawazahmed0 currency-api 的 CDN 靜態檔（同樣每日更新）。
/// 全部失敗時沿用舊快取，離線也能換算。
@MainActor
final class ExchangeRateService: ObservableObject {
    @Published private(set) var snapshot: RateSnapshot?
    @Published private(set) var isRefreshing = false
    @Published private(set) var lastErrorMessage: String?

    private let session: URLSession

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 15
            config.timeoutIntervalForResource = 30
            self.session = URLSession(configuration: config)
        }
        snapshot = Self.loadCache()
    }

    /// 超過 8 小時（或無快取）才抓；force 為使用者手動更新。
    func refreshIfNeeded(force: Bool = false) async {
        if isRefreshing { return }
        if !force, let snapshot, !snapshot.isStale() { return }
        isRefreshing = true
        defer { isRefreshing = false }

        do {
            let fresh = try await fetchFromPrimary()
            apply(fresh)
        } catch {
            do {
                let fresh = try await fetchFromFallback()
                apply(fresh)
            } catch {
                // 抓不到就沿用舊快取；完全沒快取才顯示錯誤
                if snapshot == nil {
                    lastErrorMessage = String(localized: "匯率抓取失敗，請確認網路後再試一次。")
                } else {
                    lastErrorMessage = String(localized: "匯率更新失敗，先用上次的匯率。")
                }
            }
        }
    }

    private func apply(_ fresh: RateSnapshot) {
        snapshot = fresh
        lastErrorMessage = nil
        Self.saveCache(fresh)
    }

    // MARK: - 來源

    private struct PrimaryResponse: Decodable {
        let result: String
        let baseCode: String
        let rates: [String: Double]
        let timeLastUpdateUnix: TimeInterval?

        enum CodingKeys: String, CodingKey {
            case result
            case baseCode = "base_code"
            case rates
            case timeLastUpdateUnix = "time_last_update_unix"
        }
    }

    private func fetchFromPrimary() async throws -> RateSnapshot {
        let url = URL(string: "https://open.er-api.com/v6/latest/USD")!
        let (data, response) = try await session.data(from: url)
        try Self.checkHTTP(response)
        let decoded = try JSONDecoder().decode(PrimaryResponse.self, from: data)
        // base 不是 USD 時整份匯率的意義就不同了，不能照單全收
        guard decoded.result == "success", decoded.baseCode == "USD" else {
            throw URLError(.badServerResponse)
        }
        var rates = Self.sanitized(decoded.rates)
        guard rates["TWD"] != nil, rates.count > 50 else {
            throw URLError(.badServerResponse)
        }
        rates["USD"] = 1
        return RateSnapshot(
            rates: rates,
            fetchedAt: Date(),
            providerUpdatedAt: decoded.timeLastUpdateUnix.map { Date(timeIntervalSince1970: $0) },
            sourceName: "ExchangeRate-API"
        )
    }

    /// 備援格式：{"date":"2026-12-28","usd":{"twd":33.04,"jpy":161.9,...}}（小寫代碼）
    private func fetchFromFallback() async throws -> RateSnapshot {
        let urls = [
            "https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@latest/v1/currencies/usd.json",
            "https://latest.currency-api.pages.dev/v1/currencies/usd.json",
        ]
        var lastError: Error = URLError(.badServerResponse)
        for string in urls {
            do {
                let (data, response) = try await session.data(from: URL(string: string)!)
                try Self.checkHTTP(response)
                guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let usd = object["usd"] as? [String: Any] else {
                    throw URLError(.cannotParseResponse)
                }
                var rawRates: [String: Double] = [:]
                for (code, value) in usd {
                    if let number = value as? NSNumber {
                        rawRates[code.uppercased()] = number.doubleValue
                    }
                }
                var rates = Self.sanitized(rawRates)
                rates["USD"] = 1
                guard rates["TWD"] != nil, rates.count > 50 else {
                    throw URLError(.cannotParseResponse)
                }
                let dateString = object["date"] as? String
                let providerDate = dateString.flatMap { Self.dayFormatter.date(from: $0) }
                return RateSnapshot(
                    rates: rates,
                    fetchedAt: Date(),
                    providerUpdatedAt: providerDate,
                    sourceName: "currency-api (CDN)"
                )
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    /// 濾掉 0、負數、NaN/inf 等不可能的匯率，避免污染換算與快取。
    private static func sanitized(_ rates: [String: Double]) -> [String: Double] {
        rates.filter { $0.value.isFinite && $0.value > 0 }
    }

    private static func checkHTTP(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter
    }()

    // MARK: - 本機快取

    private static var cacheURL: URL? {
        guard let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let folder = dir.appendingPathComponent("PriceTagA", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("rates.json")
    }

    private static func loadCache() -> RateSnapshot? {
        guard let url = cacheURL, let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(RateSnapshot.self, from: data)
    }

    private static func saveCache(_ snapshot: RateSnapshot) {
        guard let url = cacheURL else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(snapshot) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
