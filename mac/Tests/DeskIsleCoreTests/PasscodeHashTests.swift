import XCTest
@testable import DeskIsleCore

final class PasscodeHashTests: XCTestCase {
    /// 固定测试向量：与 Windows PasscodeHashTests / crosscheck 共用同一字面量。
    /// pin=1234, salt=00..0f, iterations=100000。
    private let vector = "v1$100000$000102030405060708090a0b0c0d0e0f$869e6c8350c5beb0acc399fbaac3b60d220433896b26a647734d0d8f1586e1fa"

    func testEncodeMatchesVector() {
        let salt = Array(0..<16).map { UInt8($0) }
        XCTAssertEqual(PasscodeHash.encode(pin: "1234", salt: salt), vector)
    }

    func testVerifyCorrectAndWrongPin() {
        XCTAssertTrue(PasscodeHash.verify(pin: "1234", stored: vector))
        XCTAssertFalse(PasscodeHash.verify(pin: "0000", stored: vector))
        XCTAssertFalse(PasscodeHash.verify(pin: "1235", stored: vector))
    }

    func testPinValidation() {
        XCTAssertTrue(PasscodeHash.isValidPin("0000"))
        XCTAssertTrue(PasscodeHash.isValidPin("9999"))
        XCTAssertFalse(PasscodeHash.isValidPin("123"))
        XCTAssertFalse(PasscodeHash.isValidPin("12345"))
        XCTAssertFalse(PasscodeHash.isValidPin("12a4"))
        XCTAssertFalse(PasscodeHash.isValidPin("１２３４")) // 全角数字不算
    }

    func testParseRejectsMalformed() {
        XCTAssertNil(PasscodeHash.parse(""))
        XCTAssertNil(PasscodeHash.parse("v1$100000$00$00"))
        XCTAssertNil(PasscodeHash.parse("v2$100000$000102030405060708090a0b0c0d0e0f$" + String(repeating: "0", count: 64)))
        XCTAssertNil(PasscodeHash.parse("v1$abc$000102030405060708090a0b0c0d0e0f$" + String(repeating: "0", count: 64)))
        XCTAssertNotNil(PasscodeHash.parse(vector))
    }

    func testLockSecondsEscalatesAndCaps() {
        XCTAssertEqual(PasscodeHash.lockSeconds(afterFailures: 4), 0)
        XCTAssertEqual(PasscodeHash.lockSeconds(afterFailures: 5), 30)
        XCTAssertEqual(PasscodeHash.lockSeconds(afterFailures: 6), 60)
        XCTAssertEqual(PasscodeHash.lockSeconds(afterFailures: 7), 120)
        XCTAssertEqual(PasscodeHash.lockSeconds(afterFailures: 100), 3600)
    }
}
