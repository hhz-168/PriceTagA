import XCTest
@testable import PriceTagA

final class PriceParserTests: XCTestCase {
    func testTaxIncludedPriceWinsOverTaxExcludedAndUnitPrice() {
        let lines = [
            RecognizedLine(text: "本体価格 278円", height: 0.05),
            RecognizedLine(text: "税込 300円", height: 0.08),
            RecognizedLine(text: "100gあたり 150円", height: 0.03),
        ]
        let candidates = PriceParser.candidates(from: lines)
        XCTAssertEqual(candidates.first?.value, 300)
    }

    func testThousandsSeparator() {
        let candidates = PriceParser.candidates(from: [
            RecognizedLine(text: "¥1,280", height: 0.1),
        ])
        XCTAssertEqual(candidates.first?.value, 1280)
    }

    func testPercentIsNotAPrice() {
        let candidates = PriceParser.candidates(from: [
            RecognizedLine(text: "20% OFF", height: 0.1),
        ])
        XCTAssertTrue(candidates.isEmpty)
    }

    func testEuropeanDecimalComma() {
        let candidates = PriceParser.candidates(from: [
            RecognizedLine(text: "€12,99", height: 0.1),
        ])
        XCTAssertEqual(candidates.first?.value ?? 0, 12.99, accuracy: 0.001)
    }

    func testQuantityUnitIsNotAPrice() {
        let candidates = PriceParser.candidates(from: [
            RecognizedLine(text: "500ml 198円", height: 0.08),
        ])
        XCTAssertEqual(candidates.map(\.value), [198])
    }

    // MARK: - 其他國家

    func testUSReceiptTotalWinsOverSubtotalAndTax() {
        let lines = [
            RecognizedLine(text: "Subtotal $10.00", height: 0.03),
            RecognizedLine(text: "Tax: $0.80", height: 0.03),
            RecognizedLine(text: "Total $10.80", height: 0.04),
        ]
        let candidates = PriceParser.candidates(from: lines, currencyCode: "USD")
        XCTAssertEqual(candidates.first?.value ?? 0, 10.80, accuracy: 0.001)
    }

    func testGermanTaxIncludedWins() {
        let lines = [
            RecognizedLine(text: "zzgl. MwSt. 10,92 €", height: 0.04),
            RecognizedLine(text: "inkl. MwSt. 12,99 €", height: 0.05),
        ]
        let candidates = PriceParser.candidates(from: lines, currencyCode: "EUR")
        XCTAssertEqual(candidates.first?.value ?? 0, 12.99, accuracy: 0.001)
    }

    func testKoreanPriceWithUnitPrice() {
        let lines = [
            RecognizedLine(text: "100g당 1,600원", height: 0.03),
            RecognizedLine(text: "12,800원", height: 0.08),
        ]
        let candidates = PriceParser.candidates(from: lines, currencyCode: "KRW")
        XCTAssertEqual(candidates.first?.value, 12800)
    }

    func testThaiPrice() {
        let candidates = PriceParser.candidates(from: [
            RecognizedLine(text: "฿129", height: 0.08),
            RecognizedLine(text: "ลด 20%", height: 0.04),
        ], currencyCode: "THB")
        XCTAssertEqual(candidates.first?.value, 129)
    }

    func testZeroDecimalCurrencyPenalizesDecimalNumber() {
        // 日圓沒有小數，300.5 多半不是售價
        let lines = [
            RecognizedLine(text: "300.5", height: 0.08),
            RecognizedLine(text: "298円", height: 0.05),
        ]
        let candidates = PriceParser.candidates(from: lines, currencyCode: "JPY")
        XCTAssertEqual(candidates.first?.value, 298)
    }

    func testThousandAbbreviation() {
        // 越南價籤常見 45K = 45,000；45kg 是重量不是價格
        let candidates = PriceParser.candidates(from: [
            RecognizedLine(text: "45K", height: 0.08),
            RecognizedLine(text: "45kg", height: 0.08),
        ], currencyCode: "VND")
        XCTAssertEqual(candidates.map(\.value), [45000])
    }

    func testParseUserAmount() {
        XCTAssertEqual(PriceParser.parseUserAmount("12,99") ?? 0, 12.99, accuracy: 0.001)
        XCTAssertEqual(PriceParser.parseUserAmount("1,280"), 1280)
        XCTAssertEqual(PriceParser.parseUserAmount("1,280.50") ?? 0, 1280.50, accuracy: 0.001)
        XCTAssertEqual(PriceParser.parseUserAmount("300"), 300)
        XCTAssertNil(PriceParser.parseUserAmount(""))
        XCTAssertNil(PriceParser.parseUserAmount("-5"))
        XCTAssertNil(PriceParser.parseUserAmount("abc"))
    }

    func testFullWidthDigits() {
        let candidates = PriceParser.candidates(from: [
            RecognizedLine(text: "３００円", height: 0.1),
        ])
        XCTAssertEqual(candidates.first?.value, 300)
    }
}
