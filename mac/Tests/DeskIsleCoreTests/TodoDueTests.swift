import XCTest
@testable import DeskIsleCore

final class TodoDueTests: XCTestCase {

    private var calendar: Calendar!
    private var today: Date!

    override func setUp() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar = cal
        today = cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 15))
    }

    func testMissingOrBrokenIsNone() {
        XCTAssertEqual(TodoDue.day(stored: nil, now: today, calendar: calendar), .none)
        XCTAssertEqual(TodoDue.day(stored: "", now: today, calendar: calendar), .none)
        XCTAssertEqual(TodoDue.day(stored: "2026-02-31", now: today, calendar: calendar), .none)
        XCTAssertNil(TodoDue.label(stored: nil, now: today, calendar: calendar))
        XCTAssertFalse(TodoDue.isAttention(nil, now: today, calendar: calendar))
    }

    func testRelativeDays() {
        XCTAssertEqual(TodoDue.day(stored: "2026-12-01", now: today, calendar: calendar), .today)
        XCTAssertEqual(TodoDue.day(stored: "2026-12-02", now: today, calendar: calendar), .tomorrow)
        XCTAssertEqual(TodoDue.day(stored: "2026-11-30", now: today, calendar: calendar), .overdue)
        XCTAssertEqual(TodoDue.day(stored: "2026-12-20", now: today, calendar: calendar), .later)
        XCTAssertEqual(TodoDue.label(stored: "2026-12-01", now: today, calendar: calendar), "今天")
        XCTAssertEqual(TodoDue.label(stored: "2026-12-02", now: today, calendar: calendar), "明天")
        XCTAssertEqual(TodoDue.label(stored: "2026-11-30", now: today, calendar: calendar), "昨天")
        XCTAssertEqual(TodoDue.label(stored: "2026-11-28", now: today, calendar: calendar), "11/28")
    }

    func testAttentionIsTodayOrOverdueOnly() {
        XCTAssertTrue(TodoDue.isAttention("2026-12-01", now: today, calendar: calendar))
        XCTAssertTrue(TodoDue.isAttention("2026-11-01", now: today, calendar: calendar))
        XCTAssertTrue(TodoDue.isOverdue("2026-11-01", now: today, calendar: calendar))
        XCTAssertFalse(TodoDue.isAttention("2026-12-02", now: today, calendar: calendar))
        XCTAssertFalse(TodoDue.isOverdue("2026-12-01", now: today, calendar: calendar))
    }

    func testStoreRoundTrip() {
        let stored = TodoDue.store(today, calendar: calendar)
        XCTAssertEqual(stored, "2026-12-01")
        XCTAssertEqual(TodoDue.day(stored: stored, now: today, calendar: calendar), .today)
    }
}
