import XCTest
import DeskIsleCore

/// 常见显示器尺寸预设表（`ScreenSizePresets`）。
///
/// 表的定位是「实时计算的预计算快照 + 三端对拍锚点」，这两条约定各有一组用例：
/// 1. **表值必须等于公式复算** —— 公式在测试里独立手写（不 import DeskIsleLayout），
///    哪天哪端的实现漂了，这组用例会先红；
/// 2. **命中边界** —— 列数非默认、屏宽非法、未收录的分辨率一律 miss（回退计算，
///    宁可 miss 也不给错值）。
final class ScreenSizePresetsTests: XCTestCase {

    /// 与三端共享的口径（mac `LayoutEngine.autoColumnWidth` / Windows
    /// `Config.CalculateStandardWidth` 同式）：floor((w − (cols+1)×gap) / cols)，下限 200。
    /// ⚠️ 故意不引用 DeskIsleLayout —— 锚点要独立于被锚的实现。
    private func formula(_ screenWidth: Double, columns: Int = 5, gap: Double = 16) -> Double {
        let calculated = ((screenWidth - Double(columns + 1) * gap) / Double(columns)).rounded(.down)
        return max(200, calculated)
    }

    func testEveryPresetMatchesFormula() {
        for (screenWidth, preset) in ScreenSizePresets.standardWidths {
            XCTAssertEqual(preset, formula(screenWidth),
                           "\(Int(screenWidth)) 档的表值漂了：表 \(preset) ≠ 公式 \(formula(screenWidth))")
        }
    }

    func testKnownAnchorValues() {
        // 三端对拍的黄金值：1920→364（当前用户外接屏）、1680→316（漂移事故里的内置屏档）。
        // 改这两行前先确认三端都同步了。
        XCTAssertEqual(ScreenSizePresets.standardWidths[1920], 364)
        XCTAssertEqual(ScreenSizePresets.standardWidths[1680], 316)
        XCTAssertEqual(ScreenSizePresets.standardWidths[1512], 283)
    }

    func testHitRequiresDefaultColumns() {
        // 命中：默认列数 5
        XCTAssertEqual(ScreenSizePresets.standardWidth(screenWidth: 1920, columns: 5), 364)
        // 列数被用户改过（4/6 都在 clamp 范围内）→ miss，回退实时计算
        XCTAssertNil(ScreenSizePresets.standardWidth(screenWidth: 1920, columns: 4))
        XCTAssertNil(ScreenSizePresets.standardWidth(screenWidth: 1920, columns: 6))
    }

    func testMissOnUncollectedOrInvalidWidth() {
        // 未收录的分辨率（如 1921）→ miss。**不做就近档位**：宁可回退计算也不给错值。
        XCTAssertNil(ScreenSizePresets.standardWidth(screenWidth: 1921, columns: 5))
        XCTAssertNil(ScreenSizePresets.standardWidth(screenWidth: 2160, columns: 5))
        // 非法屏宽
        XCTAssertNil(ScreenSizePresets.standardWidth(screenWidth: 0, columns: 5))
        XCTAssertNil(ScreenSizePresets.standardWidth(screenWidth: -1920, columns: 5))
    }
}
