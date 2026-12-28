import XCTest
@testable import PriceTagA

final class ExchangeRateTests: XCTestCase {
    private func snapshot(fetchedAt: Date) -> RateSnapshot {
        RateSnapshot(
            rates: ["USD": 1, "JPY": 160, "TWD": 32],
            fetchedAt: fetchedAt,
            providerUpdatedAt: nil,
            sourceName: "test"
        )
    }

    func testConvertJPYToTWD() {
        let result = snapshot(fetchedAt: Date()).convert(amount: 300, from: "JPY", to: "TWD")
        XCTAssertEqual(result ?? 0, 60, accuracy: 0.0001)
    }

    func testSameCurrencyReturnsAmount() {
        let result = snapshot(fetchedAt: Date()).convert(amount: 100, from: "TWD", to: "TWD")
        XCTAssertEqual(result, 100)
    }

    func testUnknownCurrencyReturnsNil() {
        let result = snapshot(fetchedAt: Date()).convert(amount: 100, from: "XXX", to: "TWD")
        XCTAssertNil(result)
    }

    func testCacheLifetimeIsEightHours() {
        let now = Date()
        XCTAssertFalse(snapshot(fetchedAt: now.addingTimeInterval(-7 * 3600)).isStale(now: now))
        XCTAssertTrue(snapshot(fetchedAt: now.addingTimeInterval(-9 * 3600)).isStale(now: now))
    }

    func testFutureFetchedAtIsStale() {
        // 系統時間被改過，快取時間落在未來也要重抓
        let now = Date()
        XCTAssertTrue(snapshot(fetchedAt: now.addingTimeInterval(24 * 3600)).isStale(now: now))
    }

    func testSmallAmountFormatting() {
        // ¥1 ≈ NT$0.2 不能顯示成 NT$ 0
        let text = CurrencyInfo.info(for: "TWD").formatted(0.2)
        XCTAssertTrue(text.contains("0.20"), text)
        XCTAssertEqual(CurrencyInfo.info(for: "TWD").formatted(61.2), "NT$ 61")
    }

    func testCountryCurrencyMapping() {
        XCTAssertEqual(CurrencyInfo.currencyCode(forCountryCode: "JP"), "JPY")
        XCTAssertEqual(CurrencyInfo.currencyCode(forCountryCode: "TW"), "TWD")
        XCTAssertEqual(CurrencyInfo.currencyCode(forCountryCode: "DE"), "EUR")
    }
}
