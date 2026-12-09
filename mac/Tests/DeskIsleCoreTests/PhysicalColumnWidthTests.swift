import XCTest
@testable import DeskIsleCore

/// 自适应标准列宽：物理尺寸定设计档，再换算到当前逻辑分辨率以保持玻璃物理毫米。
final class PhysicalColumnWidthTests: XCTestCase {

    private let builtinMM = (w: 330.8, h: 206.7)
    private let externalMM = (w: 524.4, h: 295.0)

    /// 设计档（不传当前逻辑宽）仍是 316。
    func testDesignWidthWithoutCurrentLogical() {
        let w = PhysicalColumnWidth.standardWidth(
            physicalWidthMM: builtinMM.w, physicalHeightMM: builtinMM.h, columns: 5)
        XCTAssertEqual(w, 316)
    }

    /// 同一块物理屏：1680 档 → 316；1920 档 → ≈361（316×8/7）。
    func testSamePhysicalScreenScalesPointsWithLogicalMode() {
        let at1680 = PhysicalColumnWidth.standardWidth(
            physicalWidthMM: builtinMM.w, physicalHeightMM: builtinMM.h, columns: 5,
            currentLogicalWidth: 1680)
        let at1920 = PhysicalColumnWidth.standardWidth(
            physicalWidthMM: builtinMM.w, physicalHeightMM: builtinMM.h, columns: 5,
            currentLogicalWidth: 1920)
        XCTAssertEqual(at1680, 316)
        XCTAssertEqual(at1920, 361)
    }

    /// 不同物理尺寸可以不同：15″ 内置设计 316，24″ 外接设计 364。
    func testDifferentPhysicalSizesCanDiffer() {
        let builtin = PhysicalColumnWidth.standardWidth(
            physicalWidthMM: builtinMM.w, physicalHeightMM: builtinMM.h, columns: 5)
        let external = PhysicalColumnWidth.standardWidth(
            physicalWidthMM: externalMM.w, physicalHeightMM: externalMM.h, columns: 5)
        XCTAssertEqual(builtin, 316)
        XCTAssertEqual(external, 364)
        XCTAssertNotEqual(builtin, external)
    }

    func testInvalidPhysicalSizeReturnsNilSoCallerCanFallback() {
        XCTAssertNil(PhysicalColumnWidth.standardWidth(
            physicalWidthMM: 0, physicalHeightMM: 0, columns: 5))
        XCTAssertNil(PhysicalColumnWidth.designScreenWidth(
            physicalWidthMM: -1, physicalHeightMM: 200))
    }

    func testLogicalPresetStillDiffersButIsNotThePhysicalRule() {
        XCTAssertEqual(ScreenSizePresets.standardWidth(screenWidth: 1680, columns: 5), 316)
        XCTAssertEqual(ScreenSizePresets.standardWidth(screenWidth: 1920, columns: 5), 364)
    }
}
