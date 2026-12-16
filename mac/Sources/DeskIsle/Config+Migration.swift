import Foundation
import Combine
import CoreGraphics
import DeskIsleCore
import DeskIsleLayout   // LayoutEngine.normalizedAlignMode：排列模式归一化

extension Config {
    // MARK: - 配置结构版本与迁移

    /// 当前配置结构版本。现在这份字段集合就是第一版，两端都写 `1`。
    static let currentSchemaVersion = 1

    /// 顶层 `schemaVersion`。缺字段时返回 0，调用方据此补上当前版本。
    var schemaVersion: Int {
        if let i = raw["schemaVersion"] as? Int { return i }
        if let n = raw["schemaVersion"] as? NSNumber { return n.intValue }
        return 0
    }

    /// `layoutPresets` 只认顶层。settings 里的旧键名直接去掉。返回是否改过。
    func normalizeKeyLocations() -> Bool {
        var r = raw
        var st = (r["settings"] as? [String: Any]) ?? [:]
        var changed = false

        // layoutPresets 只认顶层。settings 里若还有一份，丢掉，避免两处各写各的。
        for key in ["layoutPresets"] {
            if r[key] == nil, let v = st[key] {
                r[key] = v              // 顶层还没有 → 搬上去
                st.removeValue(forKey: key)
                changed = true
            } else if r[key] != nil, st[key] != nil {
                st.removeValue(forKey: key)   // 顶层已有权威值 → 丢掉 settings 里的副本
                changed = true
            }
        }

        for key in Self.retiredSettingKeys where st.removeValue(forKey: key) != nil {
            changed = true
        }

        if changed {
            r["settings"] = st
            raw = r
        }
        return changed
    }


    /// 已经退出的 settings 键。加载时删掉，读写只认规范键。
    static let retiredSettingKeys = [
        "edgeSnapping", "hoverPreview", "globalHotkey", "searchHotkey",
        "isLayoutLocked", "showTopBar", "alignMode"
    ]

    /// 全局「显示/隐藏」热键的持久化值。
    var globalShortcutPersisted: String? {
        settings["globalShortcut"] as? String
    }

    /// 全局搜索热键的持久化值。
    var searchShortcutPersisted: String? {
        settings["searchShortcut"] as? String
    }


    /// 把顶层版本号写成当前版本。字段本身就是这一版的形状，这里只补版本号。
    @discardableResult
    func migrate() -> Bool {
        guard schemaVersion != Self.currentSchemaVersion else { return false }
        raw["schemaVersion"] = Self.currentSchemaVersion
        return true
    }

    /// 屏幕集合变化后补跑一次「稳定键迁移」。幂等，可反复调用。
    /// 返回是否有改动（调用方据此决定要不要落盘）。
    @discardableResult
    func ensureScreenKeys() -> Bool {
        var r = raw
        let m = Self.migrateScreenKeys(in: &r, screens: liveScreenGeometries())
        guard m.changed else { return false }
        raw = r
        return true
    }

    /// 幂等补齐缺失的 `createdScreenKey`（从当前 `screenKey` 种子）。
    /// 屏幕集合变化 / 热重载后也可再跑，不覆盖已有非空值。
    @discardableResult
    func ensureCreatedScreenKeys() -> Bool {
        var r = raw
        let n = Self.seedCreatedScreenKeys(in: &r)
        guard n > 0 else { return false }
        raw = r
        return true
    }

    /// 为缺少 `createdScreenKey` 的分区写入当前 `screenKey`。返回补齐个数。
    static func seedCreatedScreenKeys(in r: inout [String: Any]) -> Int {
        guard var parts = r["partitions"] as? [[String: Any]] else { return 0 }
        var n = 0
        for i in parts.indices {
            let existing = parts[i]["createdScreenKey"] as? String
            if let existing, !existing.isEmpty { continue }
            guard let sk = parts[i]["screenKey"] as? String, !sk.isEmpty else { continue }
            parts[i]["createdScreenKey"] = sk
            n += 1
        }
        if n > 0 { r["partitions"] = parts }
        return n
    }

    /// 「按屏持久化」从运行时数字 ID 迁到稳定键的**全部字典搬运**。
    ///
    /// 三件事，全都只做「补齐 / 换算」，不删除用户的屏相关设置：
    /// 1. 分区：`screenKey` 缺失时按「坐标贴合哪块屏」补上（判据见 `ScreenKeyMigration.decide`，
    ///    拿不准就不补 —— 登录早期只枚举出内置屏是常态，那时候判出来的归属会把布局写歪）；
    /// 2. 三张按屏表（对齐模式 / 锁定 / 顶栏显隐）：数字键换算成稳定键；
    /// 3. 布局预设：同样补 `screenKey`（`screenId` 保留，供 Windows / Electron 读）。
    ///
    /// - Returns: `changed` 是否有字段被改动；`complete` 是否**全部**分区都定下了归属
    ///   （false 时调用方不得抬版本号）；`pending` 还有几个分区没定案。
    static func migrateScreenKeys(in r: inout [String: Any], screens: [ScreenGeometry])
        -> (changed: Bool, complete: Bool, pending: Int) {
        // 屏幕集合是空的：此刻任何判断都不可信（连「只有一块屏」都不成立）。
        guard !screens.isEmpty else { return (false, false, 0) }

        var changed = false
        var pending = 0
        var votes: [(legacy: String, key: String)] = []

        // 1) 分区归属 —— 按「旧数字 ID」**分组整体判**（判据见 `ScreenKeyMigration.decideGroup`）：
        //    同一组分区共享一份排版，证据合并后才有区分度；逐个判会把小分区拉去
        //    「面积更接近」的小屏，同一组布局就分裂在两块屏上了。
        if var parts = r["partitions"] as? [[String: Any]] {
            var groups: [String: [(index: Int, x: Double, y: Double, w: Double, h: Double)]] = [:]
            var order: [String] = []          // 保持分区书写顺序，写回结果可复现
            var keyless: [Int] = []           // 连数字 ID 都没有的（更老的配置）
            for i in parts.indices {
                if let k = parts[i]["screenKey"] as? String, !k.isEmpty { continue }
                if let legacy = legacyDisplayString(parts[i]["screenId"]) {
                    if groups[legacy] == nil { order.append(legacy) }
                    groups[legacy, default: []].append(
                        (i, num(parts[i]["x"]), num(parts[i]["y"]),
                         num(parts[i]["width"]), num(parts[i]["height"])))
                } else {
                    keyless.append(i)
                }
            }

            for legacy in order {
                let members = groups[legacy]!
                let rects = members.map { (x: $0.x, y: $0.y, width: $0.w, height: $0.h) }
                let preferred = screens.first { String($0.displayID) == legacy }?.key
                guard let decision = ScreenKeyMigration.decideGroup(rects: rects,
                                                                   preferredKey: preferred,
                                                                   candidates: screens),
                      decision.confident else {
                    // 拿不准（多半是屏幕还没枚举齐 / 证据不够硬）→ 保留旧归属，下次再判
                    pending += members.count
                    continue
                }
                for m in members {
                    parts[m.index]["screenKey"] = decision.match.screen.key
                    // 数字 `screenId` 同步成**此刻有效**的值：另两端 / 旧读取器仍能读到东西，
                    // 而 mac 侧从此只信 `screenKey`。
                    parts[m.index]["screenId"] = Int(decision.match.screen.displayID)
                }
                votes.append((legacy, decision.match.screen.key))
                changed = true
            }

            for i in keyless {
                let decision = ScreenKeyMigration.decide(
                    x: num(parts[i]["x"]), y: num(parts[i]["y"]),
                    width: num(parts[i]["width"]), height: num(parts[i]["height"]),
                    preferredKey: nil, candidates: screens)
                guard let decision, decision.confident else {
                    pending += 1
                    continue
                }
                parts[i]["screenKey"] = decision.match.screen.key
                parts[i]["screenId"] = Int(decision.match.screen.displayID)
                changed = true
            }
            r["partitions"] = parts
        }

        // 「这个数字当时是哪块屏」—— 分区坐标已经替我们投了票。
        let tally = ScreenKeyMigration.tallyVotes(votes)

        // 2) 按屏表
        var st = r["settings"] as? [String: Any] ?? [:]
        for key in screenTableKeys {
            guard let table = st[key] as? [String: Any], !table.isEmpty else { continue }
            var next = table
            for (rawKey, value) in table where isLegacyDisplayKey(rawKey) {
                guard let stable = ScreenKeyMigration.resolveLegacyDisplayID(rawKey, votes: tally,
                                                                            screens: screens),
                      stable != rawKey else { continue }
                // 稳定键为权威；旧数字键**删掉** —— 留着它，等系统把这个数字分给另一块屏时
                // 就会把设置「继承」过去（正是这套 bug 的老形态）。
                if next[stable] == nil { next[stable] = value }
                next.removeValue(forKey: rawKey)
                changed = true
            }
            st[key] = next
        }
        if changed { r["settings"] = st }

        // 3) 布局预设（只补键，不删；`screenId` 保留供另两端读）
        if let list = r["layoutPresets"] as? [[String: Any]] {
            var nextList: [[String: Any]] = []
            for var p in list {
                if (p["screenKey"] as? String)?.isEmpty != false,
                   let legacy = legacyDisplayString(p["screenId"]),
                   let stable = ScreenKeyMigration.resolveLegacyDisplayID(legacy, votes: tally,
                                                                         screens: screens) {
                    p["screenKey"] = stable
                    changed = true
                }
                nextList.append(p)
            }
            r["layoutPresets"] = nextList
        }

        if pending == 0 && r["schemaVersion"] as? Int != currentSchemaVersion {
            r["schemaVersion"] = currentSchemaVersion
            changed = true
        }
        return (changed, pending == 0, pending)
    }

    /// 「按屏表」的三个键名（对齐模式 / 锁定 / 顶栏显隐）。迁移与清理都以它为准。
    static let screenTableKeys = ["alignModeByScreen", "lockedByScreen", "topBarByScreen", "logicalSizeByScreen"]

    /// 判断一个按屏表的键是不是旧版「运行时数字 ID」。
    /// 稳定键一定带 `uuid:` / `dev:` 前缀（见 `ScreenIdentity`），
    /// 所以「全是数字」就是旧格式 —— 不需要额外标记字段。
    static func isLegacyDisplayKey(_ key: String) -> Bool {
        !key.isEmpty && key.allSatisfy { $0.isNumber }
    }

    /// 把配置里的 `screenId`（Int / Double / NSNumber）取成字符串形式，便于与表的键比对。
    static func legacyDisplayString(_ v: Any?) -> String? {
        if let i = v as? Int { return String(i) }
        if let d = v as? Double { return String(Int(d)) }
        if let n = v as? NSNumber { return String(n.intValue) }
        return nil
    }


}
