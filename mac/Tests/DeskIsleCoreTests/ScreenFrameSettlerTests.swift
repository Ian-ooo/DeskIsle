import XCTest
import DeskIsleCore

/// 帧稳定确认（`ScreenFrameSettler`）。
///
/// 背景：唤醒过渡期屏幕几何会先报中间态、再落到最终档位。把中间态当新分辨率
/// 立即重映射并落盘，尺寸会被永久改坏（高度只缩不放）—— 这就是「开屏后分区
/// 大小又变了」。口径：只有「连续两次观察一致且 ≠ 稳定基线」才算确认换档。
final class ScreenFrameSettlerTests: XCTestCase {

    /// 用轻量结构代替 CGRect，确保规则本身与平台几何类型无关。
    private struct F: Equatable {
        var w: Double
        var h: Double
    }

    private let base: [String: F] = ["A": F(w: 1920, h: 1200), "B": F(w: 1920, h: 1080)]

    // MARK: - 无变化

    func testNoChangeProducesNothing() {
        let d = ScreenFrameSettler.decide(stable: base, lastObserved: base, current: base)
        XCTAssertTrue(d.confirmed.isEmpty)
        XCTAssertTrue(d.changedKeys.isEmpty)
        XCTAssertFalse(d.transitioning)
    }

    // MARK: - 过渡态（关键：一个字节都不许写）

    func testFirstSightingOfChangeIsTransitioningOnly() {
        let now: [String: F] = ["A": F(w: 1680, h: 1050), "B": base["B"]!]
        let d = ScreenFrameSettler.decide(stable: base, lastObserved: base, current: now)
        XCTAssertTrue(d.transitioning, "第一次看到变化只能算过渡，不能确认")
        XCTAssertTrue(d.confirmed.isEmpty, "过渡期不得产出重映射依据")
        XCTAssertEqual(d.changedKeys, ["A"])
    }

    func testFlipFlopStaysTransitioning() {
        // 中间态 F1 → 又一个中间态 F2：仍旧不一致，必须继续推迟
        let f1: [String: F] = ["A": F(w: 1680, h: 1050), "B": base["B"]!]
        let f2: [String: F] = ["A": F(w: 1440, h: 900), "B": base["B"]!]
        let d = ScreenFrameSettler.decide(stable: base, lastObserved: f1, current: f2)
        XCTAssertTrue(d.transitioning)
        XCTAssertTrue(d.confirmed.isEmpty)
        XCTAssertEqual(d.changedKeys, ["A"])
    }

    // MARK: - 确认换档

    func testStableChangeIsConfirmedWithTrueOldValue() {
        // 两次观察一致（1680）≠ 基线（1920）→ 确认，old 必须是**基线**而不是上一次观察
        let now: [String: F] = ["A": F(w: 1680, h: 1050), "B": base["B"]!]
        let d = ScreenFrameSettler.decide(stable: base, lastObserved: now, current: now)
        XCTAssertFalse(d.transitioning)
        XCTAssertEqual(d.changedKeys, ["A"])
        guard let pair = d.confirmed["A"] else { return XCTFail("应确认屏 A 换档") }
        XCTAssertEqual(pair.old, F(w: 1920, h: 1200))
        XCTAssertEqual(pair.new, F(w: 1680, h: 1050))
        XCTAssertNil(d.confirmed["B"], "没变的屏不得产出重映射")
    }

    func testOnlyChangedScreensAreConfirmed() {
        let now: [String: F] = ["A": base["A"]!, "B": F(w: 1440, h: 900)]
        let d = ScreenFrameSettler.decide(stable: base, lastObserved: now, current: now)
        XCTAssertEqual(d.changedKeys, ["B"])
        XCTAssertNotNil(d.confirmed["B"])
        XCTAssertNil(d.confirmed["A"])
    }

    // MARK: - 插拔

    func testNewScreenIsChangedButHasNoOldValue() {
        // 新插的屏在基线里没有 → 计入 changedKeys，但没有「旧值」可映射
        var now = base
        now["C"] = F(w: 2560, h: 1440)
        let d = ScreenFrameSettler.decide(stable: base, lastObserved: now, current: now)
        XCTAssertEqual(d.changedKeys, ["C"])
        XCTAssertTrue(d.confirmed.isEmpty, "新屏没有旧几何，不能产出重映射对")
        XCTAssertFalse(d.transitioning)
    }

    func testUnpluggedScreenIsIgnored() {
        // 拔掉的屏：本判定只看 current 的键；基线清理由调用方负责
        let current: [String: F] = ["A": base["A"]!]
        let d = ScreenFrameSettler.decide(stable: base, lastObserved: current, current: current)
        XCTAssertTrue(d.confirmed.isEmpty)
        XCTAssertTrue(d.changedKeys.isEmpty)
        XCTAssertFalse(d.transitioning)
    }

    // MARK: - 过渡中回到原值

    func testReturnToBaselineAfterTransientConfirmsNothing() {
        // 中间态 1680 → 又回到 1920：changedKeys 为空 → 调用方既不落盘也不安排确认。
        // （transitioning 仍为 true，因为与上次观察不同；行为闸门是 changedKeys 非空。）
        let now = base
        let mid: [String: F] = ["A": F(w: 1680, h: 1050), "B": base["B"]!]
        let d = ScreenFrameSettler.decide(stable: base, lastObserved: mid, current: now)
        XCTAssertTrue(d.transitioning, "与上次观察不同，仍算在动")
        XCTAssertTrue(d.changedKeys.isEmpty, "已回到基线 → 无变化")
        XCTAssertTrue(d.confirmed.isEmpty)
    }
}
