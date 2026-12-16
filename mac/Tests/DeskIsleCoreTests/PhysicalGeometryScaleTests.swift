import XCTest
@testable import DeskIsleCore

final class PhysicalGeometryScaleTests: XCTestCase {

    /// 内建屏实测：1680×1050 → 1920×1200，两轴都是 8/7。
    func testBuiltinScale1680to1920PreservesPhysical() {
        let old = PhysicalGeometryScale.Frame(x: 16, y: 100, width: 316, height: 874)
        let scaled = PhysicalGeometryScale.scaleFrame(
            old,
            oldLogicalWidth: 1680, oldLogicalHeight: 1050,
            newLogicalWidth: 1920, newLogicalHeight: 1200
        )
        XCTAssertNotNil(scaled)
        // 316 * 8/7 ≈ 361.14 → 361；874 * 8/7 ≈ 998.86 → 999
        XCTAssertEqual(scaled?.width, 361)
        XCTAssertEqual(scaled?.height, 999)
        XCTAssertEqual(scaled?.x, 18)   // 16 * 8/7 ≈ 18.29
        XCTAssertEqual(scaled?.y, 114)  // 100 * 8/7 ≈ 114.29
    }

    /// 反向：1920×1200 → 1680×1050。
    func testBuiltinScale1920to1680() {
        let old = PhysicalGeometryScale.Frame(x: 18, y: 114, width: 361, height: 999)
        let scaled = PhysicalGeometryScale.scaleFrame(
            old,
            oldLogicalWidth: 1920, oldLogicalHeight: 1200,
            newLogicalWidth: 1680, newLogicalHeight: 1050
        )
        XCTAssertNotNil(scaled)
        XCTAssertEqual(scaled?.width, 316)  // 361 * 7/8 = 315.875 → 316
        XCTAssertEqual(scaled?.height, 874) // 999 * 7/8 = 874.125 → 874
        XCTAssertEqual(scaled?.x, 16)       // 18 * 7/8 = 15.75 → 16
        XCTAssertEqual(scaled?.y, 100)      // 114 * 7/8 = 99.75 → 100
    }

    /// 逻辑尺寸不变 → 不改。
    func testNoChangeWhenLogicalUnchanged() {
        let old = PhysicalGeometryScale.Frame(x: 16, y: 100, width: 316, height: 874)
        let scaled = PhysicalGeometryScale.scaleFrame(
            old,
            oldLogicalWidth: 1920, oldLogicalHeight: 1200,
            newLogicalWidth: 1920, newLogicalHeight: 1200
        )
        XCTAssertNil(scaled)
        XCTAssertNil(PhysicalGeometryScale.axisFactor(oldLogical: 1920, newLogical: 1920))
    }

    /// 虚拟屏：无物理毫米 / 无效毫米时仍按逻辑比换算。
    func testVirtualScreenFallsBackToLogicalRatio() {
        let old = PhysicalGeometryScale.Frame(x: 0, y: 0, width: 200, height: 100)
        let scaled = PhysicalGeometryScale.scaleFrame(
            old,
            oldLogicalWidth: 1000, oldLogicalHeight: 800,
            newLogicalWidth: 2000, newLogicalHeight: 1600,
            oldPhysicalWidthMM: nil, oldPhysicalHeightMM: nil,
            newPhysicalWidthMM: 0, newPhysicalHeightMM: 0
        )
        XCTAssertNotNil(scaled)
        XCTAssertEqual(scaled?.width, 400)
        XCTAssertEqual(scaled?.height, 200)
    }

    /// 物理毫米也变时：完整 ppm 公式。
    func testPhysicalMMAdjustsFactor() {
        // 逻辑加倍但毫米也加倍 → 点尺寸应不变
        let f = PhysicalGeometryScale.axisFactor(
            oldLogical: 1000, newLogical: 2000,
            oldPhysicalMM: 100, newPhysicalMM: 200
        )
        XCTAssertNil(f)

        // 逻辑不变、毫米减半 → 点尺寸应加倍（保持物理）
        let f2 = PhysicalGeometryScale.axisFactor(
            oldLogical: 1000, newLogical: 1000,
            oldPhysicalMM: 200, newPhysicalMM: 100
        )
        XCTAssertEqual(f2!, 2.0, accuracy: 0.0001)
    }

    func testInvalidLogicalSkipped() {
        XCTAssertNil(PhysicalGeometryScale.axisFactor(oldLogical: 0, newLogical: 1920))
        // 两轴旧逻辑都无效 → 整帧跳过
        XCTAssertNil(PhysicalGeometryScale.scaleFrame(
            .init(x: 0, y: 0, width: 10, height: 10),
            oldLogicalWidth: 0, oldLogicalHeight: 0,
            newLogicalWidth: 1920, newLogicalHeight: 1200
        ))
        // 仅宽轴无效：高轴仍可换算
        let partial = PhysicalGeometryScale.scaleFrame(
            .init(x: 0, y: 0, width: 10, height: 10),
            oldLogicalWidth: 0, oldLogicalHeight: 1000,
            newLogicalWidth: 1920, newLogicalHeight: 2000
        )
        XCTAssertNotNil(partial)
        XCTAssertEqual(partial?.width, 10)
        XCTAssertEqual(partial?.height, 20)
    }

    /// 仅宽轴变化时只动 x/width。
    func testWidthOnlyScale() {
        let old = PhysicalGeometryScale.Frame(x: 10, y: 50, width: 100, height: 200)
        let scaled = PhysicalGeometryScale.scaleFrame(
            old,
            oldLogicalWidth: 1000, oldLogicalHeight: 800,
            newLogicalWidth: 2000, newLogicalHeight: 800
        )
        XCTAssertNotNil(scaled)
        XCTAssertEqual(scaled?.x, 20)
        XCTAssertEqual(scaled?.width, 200)
        XCTAssertEqual(scaled?.y, 50)
        XCTAssertEqual(scaled?.height, 200)
    }

    /// 用户拖出的自定义宽度（非黄金值 400）照样等比缩放：物理毫米不变要求它在
    /// 玻璃上占同样大小。`isCustomWidth` 只挡旧的「档位重映射」，不挡本等比换算。
    func testCustomWidthStillScalesToKeepPhysicalSize() {
        let old = PhysicalGeometryScale.Frame(x: 16, y: 100, width: 400, height: 500)
        let scaled = PhysicalGeometryScale.scaleFrame(
            old,
            oldLogicalWidth: 1680, oldLogicalHeight: 1050,
            newLogicalWidth: 1920, newLogicalHeight: 1200
        )
        XCTAssertNotNil(scaled)
        // 400 * 8/7 ≈ 457.14 → 457；500 * 8/7 ≈ 571.43 → 571
        XCTAssertEqual(scaled?.width, 457)
        XCTAssertEqual(scaled?.height, 571)
    }

    func testNoStoredBaselineRecordsCurrentWithoutScalingGeometry() {
        let d = PhysicalGeometryScale.baselineDecision(
            storedWidth: nil, storedHeight: nil,
            currentWidth: 1680, currentHeight: 1050)
        XCTAssertTrue(d.recordBaseline)
        XCTAssertFalse(d.scalePartitions)
    }

    func testUnchangedBaselineDoesNotRewriteGeometry() {
        let d = PhysicalGeometryScale.baselineDecision(
            storedWidth: 1680, storedHeight: 1050,
            currentWidth: 1680, currentHeight: 1050)
        XCTAssertFalse(d.recordBaseline)
        XCTAssertFalse(d.scalePartitions)
    }

    func testChangedBaselineAllowsPartitionScaleAndRecords() {
        let d = PhysicalGeometryScale.baselineDecision(
            storedWidth: 1680, storedHeight: 1050,
            currentWidth: 1920, currentHeight: 1200)
        XCTAssertTrue(d.recordBaseline)
        XCTAssertTrue(d.scalePartitions)
    }

    func testInvalidCurrentLogicalSkipsBaseline() {
        let d = PhysicalGeometryScale.baselineDecision(
            storedWidth: nil, storedHeight: nil,
            currentWidth: 0, currentHeight: 0)
        XCTAssertFalse(d.recordBaseline)
        XCTAssertFalse(d.scalePartitions)
    }
}
