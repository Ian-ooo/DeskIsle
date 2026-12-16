import XCTest
@testable import DeskIsleCore

final class PasscodeAutoLockTests: XCTestCase {
    /// 与 Windows 单测 / crosscheck 共用同一组字面量。
    private let idleCases: [(Double, Int, Bool)] = [
        (0, 0, false), (9999, 0, false),
        (119, 2, false), (120, 2, true),
        (179, 3, false), (180, 3, true),
        (299, 5, false), (300, 5, true),
        (-1, 5, false),
    ]

    func testShouldLockBoundary() {
        for (idle, minutes, expected) in idleCases {
            XCTAssertEqual(PasscodeAutoLock.shouldLock(idleSeconds: idle, minutes: minutes), expected,
                           "idle=\(idle) minutes=\(minutes)")
        }
    }

    func testDisabledNeverLocks() {
        XCTAssertFalse(PasscodeAutoLock.shouldLock(idleSeconds: 86400, minutes: 0))
    }

    func testNormalizeFallsBackToDefault() {
        let cases: [(Int, Int)] = [(-1, 2), (0, 0), (2, 2), (3, 3), (5, 5), (7, 2), (10, 2), (11, 2), (999, 2)]
        for (input, expected) in cases {
            XCTAssertEqual(PasscodeAutoLock.normalize(input), expected, "input=\(input)")
        }
        XCTAssertEqual(PasscodeAutoLock.defaultMinutes, 2)
    }
}
