import XCTest
@testable import DeskIsleCore

/// 分区归属屏的迁移判据。
///
/// 这里守的是**「一次重启不会悄悄改掉用户布局」**：上一版把 `CGDirectDisplayID` 当持久标识，
/// 而它是每次开机重新分配的数字 —— 两次开机之间，配置里那个数字对上的可能是另一块屏，
/// 或者干脆不存在。于是启动时分区被塞进内置屏、再按内置屏重算宽高，
/// 用户看到的就是「重启后我的分区变窄变矮、还换了屏」。
///
/// 样本取自真实出事现场（`~/Library/Application Support/deskisle/history/`）：
/// 364×1055 @ (396,100) 是 1920×1080 外接屏上的布局，重启后它的 `screenId` 却指到了
/// 1680×1050 的内置屏。判据必须能认出「外接屏溢 75、内置屏溢 105」这件事，
/// 并且在屏幕集合**还没枚举齐**时按兵不动。
final class ScreenKeyMigrationTests: XCTestCase {

    private let builtin = ScreenGeometry(key: "uuid:BUILTIN", displayID: 69734406,
                                        width: 1680, height: 1050, isBuiltin: true,
                                        standardColumnWidth: 316)
    private let external = ScreenGeometry(key: "uuid:EXTERNAL", displayID: 2026465811,
                                          width: 1920, height: 1080, isBuiltin: false,
                                          standardColumnWidth: 364)

    // MARK: - 越界距离

    func testNoOverflowWhenInside() {
        XCTAssertEqual(ScreenKeyMigration.overflow(x: 0, y: 0, width: 364, height: 200,
                                                  in: builtin), 0)
    }

    /// 贴边不越界：分区底边正好压在屏幕底沿是合法布局（常见于「贴底的分区」）。
    func testFlushWithEdgesHasNoOverflow() {
        XCTAssertEqual(ScreenKeyMigration.overflow(x: 1316, y: 850, width: 364, height: 200,
                                                  in: builtin), 0)
    }

    /// 1pt 容差：配置是取整后的整数，缩放屏的 frame 可能差一点点。
    func testOnePointOverflowTolerated() {
        let d = ScreenKeyMigration.decide(x: 0, y: 0, width: 1681, height: 1050,
                                         preferredKey: builtin.key, candidates: [builtin])
        XCTAssertEqual(d?.match.fits, true)
        XCTAssertEqual(d?.confident, true)
    }

    /// 负坐标说明这坨坐标本来就不是给这块屏准备的（旧版本允许拖出屏幕）。
    func testNegativeOriginCountsAsOverflow() {
        XCTAssertEqual(ScreenKeyMigration.overflow(x: -40, y: 0, width: 364, height: 200,
                                                  in: builtin), 40)
    }

    // MARK: - 挑屏与可信度

    /// **本轮修的现场**：两份证据都在时判给外接屏 —— 这正是「不再按内置屏重算宽高」的前提。
    func testRealWorldDriftPicksExternalScreen() {
        let d = ScreenKeyMigration.decide(x: 396, y: 100, width: 364, height: 1055,
                                         preferredKey: builtin.key,
                                         candidates: [builtin, external])
        XCTAssertEqual(d?.match.screen.key, external.key)
        XCTAssertEqual(d?.confident, true)
    }

    /// 同一份坐标，但**外接屏还没枚举出来**（登录早期的常态）：
    /// 此时既不该改归属，也不该把「内置屏」固化进配置 —— 必须判成不可信，等下一次再判。
    func testEarlyLaunchDoesNotFreezeBuiltin() {
        let d = ScreenKeyMigration.decide(x: 396, y: 100, width: 364, height: 1055,
                                         preferredKey: builtin.key,
                                         candidates: [builtin])
        XCTAssertEqual(d?.match.screen.key, builtin.key)
        XCTAssertEqual(d?.confident, false)
    }

    /// 反过来：几何上讲得通时不折腾。旧归属装得下就直接认它，
    /// 哪怕另一块屏「更大更合适」。（列宽取 316 = 内置屏指纹，避免被 364 的指纹抢走判断。）
    func testPreferenceWinsWhenItFits() {
        let d = ScreenKeyMigration.decide(x: 40, y: 100, width: 316, height: 200,
                                         preferredKey: builtin.key,
                                         candidates: [builtin, external])
        XCTAssertEqual(d?.match.screen.key, builtin.key)
        XCTAssertEqual(d?.confident, true)
    }

    /// 没有旧归属（连数字 ID 都没有）时，都装得下就选**面积更接近**的那块：
    /// 一份为小屏排的布局挪到大屏上也装得下，但反向不成立。
    /// （宽度取 500 —— 与两块屏的指纹都不沾边，专门考面积这条次级判据。）
    func testClosestAreaWithoutPreference() {
        let d = ScreenKeyMigration.decide(x: 40, y: 100, width: 500, height: 200,
                                         preferredKey: nil,
                                         candidates: [external, builtin])
        XCTAssertEqual(d?.match.screen.key, builtin.key)
        XCTAssertEqual(d?.confident, true)
    }

    /// 屏幕集合还没枚举出来 → **不做任何判断**（宁可晚 2 秒定归属，也不要在中途写歪）。
    func testEmptyCandidatesYieldsNil() {
        XCTAssertNil(ScreenKeyMigration.decide(x: 0, y: 0, width: 364, height: 200,
                                              preferredKey: nil, candidates: []))
    }

    /// 同型号双屏（面积相同）：都装得下时优先外接屏。
    func testEqualAreaPrefersExternal() {
        let twin = ScreenGeometry(key: "uuid:TWIN", displayID: 9,
                                 width: 1680, height: 1050, isBuiltin: false)
        let d = ScreenKeyMigration.decide(x: 0, y: 0, width: 364, height: 200,
                                         preferredKey: nil, candidates: [builtin, twin])
        XCTAssertEqual(d?.match.screen.key, twin.key)
    }

    // MARK: - 分组整体判 + 宽度指纹

    /// 真实现场（重启前快照）：5 个分区都挂在一个数字 ID 下，列宽 364 是 1920 屏的指纹
    /// （1680 屏算出来是 316）。即便它们的包围盒在两块屏上都只溢出几十个点，
    /// 宽度指纹也应直接判给外接屏。
    func testGroupWidthFingerprintPicksExternal() {
        let rects: [(x: Double, y: Double, width: Double, height: Double)] = [
            (16, 100, 364, 1055), (396, 100, 364, 240), (396, 356, 364, 240),
            (396, 612, 364, 245), (396, 873, 364, 200),
        ]
        let d = ScreenKeyMigration.decideGroup(rects: rects, preferredKey: builtin.key,
                                              candidates: [builtin, external])
        XCTAssertEqual(d?.match.screen.key, external.key)
        XCTAssertEqual(d?.confident, true)
    }

    /// 反方向的现场（重启后用户自己重新排过的状态）：列宽 316 是内置屏的指纹，
    /// 这时**不该**被「外接屏更大」拽走 —— 用户此刻的布局就该原样保留。
    func testGroupWidthFingerprintKeepsBuiltinArrangement() {
        let rects: [(x: Double, y: Double, width: Double, height: Double)] = [
            (16, 100, 316, 965), (348, 100, 316, 240), (348, 356, 316, 314),
            (348, 686, 316, 200), (680, 100, 316, 200),
        ]
        let d = ScreenKeyMigration.decideGroup(rects: rects, preferredKey: builtin.key,
                                              candidates: [builtin, external])
        XCTAssertEqual(d?.match.screen.key, builtin.key)
        XCTAssertEqual(d?.confident, true)
    }

    /// 拿不到标准列宽（固定宽度模式 / 调用方没注入）→ 退回越界判据，不炸。
    func testGroupWithoutWidthFingerprintFallsBackToOverflow() {
        let noFingerprint = [
            ScreenGeometry(key: "uuid:BUILTIN", displayID: 69734406,
                           width: 1680, height: 1050, isBuiltin: true),
            ScreenGeometry(key: "uuid:EXTERNAL", displayID: 2026465811,
                           width: 1920, height: 1080, isBuiltin: false),
        ]
        let rects: [(x: Double, y: Double, width: Double, height: Double)] = [
            (16, 100, 364, 1055), (396, 873, 364, 200),
        ]
        let d = ScreenKeyMigration.decideGroup(rects: rects, preferredKey: builtin.key,
                                              candidates: noFingerprint)
        // 包围盒 1073 高：内置屏溢 23、外接屏溢 0 → 判外接屏；
        // 优势 22pt 远超容差 → 这个结论可信（旧归属明显讲不通时才允许搬家）
        XCTAssertEqual(d?.match.screen.key, external.key)
        XCTAssertEqual(d?.confident, true)
    }

    /// 组内宽度不一致（用户手动改过某个分区）→ 取出现最多的那个做指纹。
    func testDominantWidthIgnoresOutliers() {
        XCTAssertEqual(ScreenKeyMigration.dominantWidth([364, 364, 500, 364, 240]), 364)
        XCTAssertNil(ScreenKeyMigration.dominantWidth([364, 316]))   // 并列 → 没有指纹
        XCTAssertNil(ScreenKeyMigration.dominantWidth([]))
    }

    /// ±1pt 内的浮点宽度要算同一个簇；用 Int(rounded()) 分桶会把 315.4 / 316.4 拆开。
    func testDominantWidthClustersWithinOnePoint() {
        XCTAssertEqual(ScreenKeyMigration.dominantWidth([315.4, 316.4, 316.4]), 316)
        XCTAssertNil(ScreenKeyMigration.dominantWidth([315.4, 316.4, 500.0, 501.0]))
    }

    /// 同宽双屏：指纹命中两块 → 无区分度，退回越界判据（这里都装得下 → 认旧归属）。
    func testAmbiguousWidthFingerprintKeepsPreference() {
        let twin = ScreenGeometry(key: "uuid:TWIN", displayID: 9,
                                 width: 1680, height: 1050, isBuiltin: false,
                                 standardColumnWidth: 316)
        let d = ScreenKeyMigration.decideGroup(rects: [(40, 100, 316, 200)],
                                              preferredKey: twin.key,
                                              candidates: [builtin, twin])
        XCTAssertEqual(d?.match.screen.key, twin.key)
        XCTAssertEqual(d?.confident, true)
    }

    /// 空组 → 不判断。
    func testEmptyGroupYieldsNil() {
        XCTAssertNil(ScreenKeyMigration.decideGroup(rects: [], preferredKey: nil,
                                                   candidates: [builtin, external]))
    }

    // MARK: - 旧数字 ID → 稳定键

    /// 同一个数字 ID 下挂着的分区一致指向某块屏 → 这张票成立。
    func testVotesResolveLegacyID() {
        let votes = ScreenKeyMigration.tallyVotes([("69734406", "uuid:EXTERNAL"),
                                                   ("69734406", "uuid:EXTERNAL")])
        XCTAssertEqual(ScreenKeyMigration.resolveLegacyDisplayID("69734406", votes: votes,
                                                                screens: [builtin, external]),
                       external.key)
    }

    /// 自相矛盾的票（同一数字被投给两块屏）→ 作废，退回按当前 ID 解析。
    /// 宁可拿到一个「可能不对但可复原」的值，也不要凭多数决去改用户布局。
    func testConflictingVotesAreDropped() {
        let votes = ScreenKeyMigration.tallyVotes([("69734406", "uuid:EXTERNAL"),
                                                   ("69734406", "uuid:BUILTIN")])
        XCTAssertTrue(votes.isEmpty)
        XCTAssertEqual(ScreenKeyMigration.resolveLegacyDisplayID("69734406", votes: votes,
                                                                screens: [builtin, external]),
                       builtin.key)
    }

    /// 票优先于当前 ID：即便这个数字此刻指向内置屏，分区坐标已经证明它当时是外接屏。
    func testVotesBeatCurrentIDResolution() {
        let votes = ScreenKeyMigration.tallyVotes([("69734406", "uuid:EXTERNAL")])
        XCTAssertEqual(ScreenKeyMigration.resolveLegacyDisplayID("69734406", votes: votes,
                                                                screens: [builtin, external]),
                       external.key)
    }

    /// 既没票、数字也不在线 → 无从判断（调用方保留旧键，不删数据）。
    func testUnknownLegacyIDResolvesToNil() {
        XCTAssertNil(ScreenKeyMigration.resolveLegacyDisplayID("2077749241", votes: [:],
                                                              screens: [builtin, external]))
    }

    // MARK: - 新屏批量误挂回滚

    func testMassReassignRevertWhenManyLandOnNewScreen() {
        let builtinKey = "uuid:A723F257-848D-4DD1-287C-51449D463ADD"
        let externalKey = "uuid:3FF544BD-0266-6689-112C-937D0EF656C7"
        let idxs = ScreenKeyMigration.indicesForMassReassignRevert(
            screenKeys: [externalKey, externalKey, externalKey],
            createdKeys: [builtinKey, builtinKey, builtinKey],
            newlyAppearedKeys: [externalKey])
        XCTAssertEqual(idxs, [0, 1, 2])
    }

    func testMassReassignIgnoresSingleVictim() {
        let builtinKey = "uuid:builtin"
        let externalKey = "uuid:external"
        // 三个分区里只有一个落到新屏：不像「整锅端走」，不回滚
        let idxs = ScreenKeyMigration.indicesForMassReassignRevert(
            screenKeys: [externalKey, builtinKey, builtinKey],
            createdKeys: [builtinKey, builtinKey, builtinKey],
            newlyAppearedKeys: [externalKey])
        XCTAssertTrue(idxs.isEmpty)
    }

    func testMassReassignRevertsSolePartition() {
        let builtinKey = "uuid:builtin"
        let externalKey = "uuid:external"
        let idxs = ScreenKeyMigration.indicesForMassReassignRevert(
            screenKeys: [externalKey],
            createdKeys: [builtinKey],
            newlyAppearedKeys: [externalKey])
        XCTAssertEqual(idxs, [0], "唯一分区被挂到新屏也要救")
    }

    func testMassReassignSkipsMissingCreatedKey() {
        let externalKey = "uuid:external"
        let idxs = ScreenKeyMigration.indicesForMassReassignRevert(
            screenKeys: [externalKey, externalKey],
            createdKeys: ["", ""],
            newlyAppearedKeys: [externalKey])
        XCTAssertTrue(idxs.isEmpty)
    }

    func testMassReassignNoOpWithoutNewScreens() {
        let builtinKey = "uuid:builtin"
        let idxs = ScreenKeyMigration.indicesForMassReassignRevert(
            screenKeys: [builtinKey, builtinKey],
            createdKeys: [builtinKey, builtinKey],
            newlyAppearedKeys: [])
        XCTAssertTrue(idxs.isEmpty)
    }
}
