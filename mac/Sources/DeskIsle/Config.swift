import Foundation
import Combine
import CoreGraphics
import DeskIsleCore
import DeskIsleLayout   // LayoutEngine.normalizedAlignMode：排列模式归一化

/// 配置的唯一真值：以字典持有原始 JSON，读写全程保留未知字段，
/// 避免用 Codable 子集重编码时把 Electron 版的字段丢掉。
///
/// 注意：`raw` 不是 @Published。UI 关心的变化（置顶/待办/便签/分区增删）通过
/// `updateUI` 递增 `revision` 触发重渲染；纯位置变化走 `updateQuiet`，不触发重渲染
/// （拖动时窗口每帧都会 didMove，若每次都重渲染整棵树会卡）。
final class Config: ObservableObject {
    @Published private(set) var revision = 0
    private(set) var raw: [String: Any] = [:]
    let url: URL
    /// 最近一次本应用落盘的时间。配置热重载用它区分「自己写的」和「外部改的」：
    /// 自己保存会触发文件 watcher，若不区分就会 save → watcher → rebuild 的自触发死循环。
    private(set) var lastSaveTime = Date.distantPast
    /// 「显示/隐藏分区」（幽灵模式）—— 临时内存态，不落盘（重启默认全部显示）。
    /// 多显示器下**按屏独立**：每台显示器各自控制自己屏内分区的显隐，
    /// 因此存的是「已隐藏的显示器 ID 集合」而不是一个全局布尔。
    /// 需可观察，以便顶栏眼睛按钮的高亮态随切换刷新。
    @Published private(set) var hiddenScreens: Set<CGDirectDisplayID> = []

    /// 指定显示器上的分区当前是否处于隐藏态。
    func isScreenHidden(_ screenID: CGDirectDisplayID) -> Bool {
        hiddenScreens.contains(screenID)
    }

    /// 设置指定显示器上分区的显隐。
    func setScreenHidden(_ screenID: CGDirectDisplayID, _ hidden: Bool) {
        if hidden { hiddenScreens.insert(screenID) } else { hiddenScreens.remove(screenID) }
    }

    /// 切换指定显示器上分区的显隐。
    func toggleScreenHidden(_ screenID: CGDirectDisplayID) {
        setScreenHidden(screenID, !isScreenHidden(screenID))
    }

    /// 显示器被拔掉后清理其隐藏态，避免 ID 复用导致误判。
    func pruneHiddenScreens(keeping ids: Set<CGDirectDisplayID>) {
        let next = hiddenScreens.intersection(ids)
        if next != hiddenScreens { hiddenScreens = next }
    }

    // MARK: - 注入：屏幕环境

    /// 当前在线显示器的几何 + 稳定键。**由 AppDelegate 注入**。
    ///
    /// 为什么要注入而不是让 Config 自己去问 `NSScreen`：迁移判据（「这坨坐标原本属于哪块屏」）
    /// 是纯逻辑，放在 `DeskIsleCore.ScreenKeyMigration` 里可以被单测覆盖 ——
    /// 这类代码写错不报错，只表现为「某次重启后布局莫名其妙变了」，事后无法复现，
    /// 只能靠断言兜住。Config 只做字典搬运。
    ///
    /// 未注入时返回空集合 = 迁移一律推迟（宁可不迁，也不要瞎判）。
    var liveScreenGeometries: () -> [ScreenGeometry] = { [] }

    /// 运行时 ID → 稳定键。**由 AppDelegate 注入**（同一个注入点）。
    ///
    /// 未注入时退化为 `String(displayID)`，即「按屏表」仍按旧格式读写 —— 与 v3 行为一致，
    /// 不会因为漏注入而崩，也不会把表写坏。
    var stableKeyForDisplay: (CGDirectDisplayID) -> String = { String($0) }

    init(url: URL) { self.url = url }

    /// 确保配置所在目录存在。
    /// ⚠️ 必须显式创建：`~/Library/Application Support/deskisle/` 在首次运行时并不存在，
    /// 而 `Data.write(to:)` 不会自动建目录 —— 缺了这一步保存会**静默失败**，
    /// 表现为「分区能用、重启后全部消失」。
    private func ensureDirectory() {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            } catch {
                NSLog("[DeskIsle] 配置目录创建失败: %@", error.localizedDescription)
            }
        }
    }

    @discardableResult
    func load() -> Bool {
        ensureDirectory()
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            // 首次运行（文件尚不存在）属正常情况，不是错误
            NSLog("[DeskIsle] 未找到配置文件，按空配置启动: %@", url.path)
            return false
        }
        raw = obj
        // 顶层字段被另两端写进 settings 时搬回来（幂等）；搬动了也算一次迁移，需要落盘
        let moved = normalizeKeyLocations()
        // 已下线类型的分区直接剔掉（当前是 `collection` 文件收集箱）
        let dropped = dropRemovedPartitionTypes()
        // 整份配置换掉了：视图侧缓存（徽标计数等）必须全部作废，
        // 否则热重载、恢复历史快照之后界面还显示换掉之前的内容。
        invalidateAllViewCaches()
        didMigrate = migrate() || moved || dropped
        return true
    }

    /// 原子写回：临时文件 + rename，并把上一份复制成 .bak（与 Electron 一致）。
    ///
    /// ⚠️ rename 会替换 inode：任何**监听本文件 fd** 的 watcher 在第一次 save 后就会
    /// 失效（fd 指向已删除的旧 inode，永远不再收到事件）。热重载必须监听**所在目录**
    /// 并比较 mtime（见 AppDelegate.startConfigWatching），不能监听文件本身。
    /// - Parameter forceSnapshot: **忽略历史快照的节流闸门**，无条件给即将被覆盖的这一份留底。
    ///   只在「马上要用旧快照覆盖当前配置」之前传 true（见 `ConfigHistory.shouldSnapshot` 的注释）：
    ///   那一刻往往刚刚才保存过，走闸门会被判「距上次太近」而跳过，于是步子迈出去了、
    ///   底却没留 —— UI 承诺的「之后仍可恢复回来」当场失效。
    func save(forceSnapshot: Bool = false) {
        let fm = FileManager.default
        lastSaveTime = Date()
        ensureDirectory()   // 兜底：目录被清理后仍能恢复写入
        pushHistorySnapshot(force: forceSnapshot)   // 先给「即将被覆盖的这一份」留快照
        let bak = url.appendingPathExtension("bak")
        if fm.fileExists(atPath: url.path) {
            try? fm.removeItem(at: bak)
            try? fm.copyItem(at: url, to: bak)
        }
        guard let data = try? JSONSerialization.data(withJSONObject: raw,
                                                     options: [.prettyPrinted, .sortedKeys]) else { return }
        let tmp = url.appendingPathExtension("tmp")
        do {
            try data.write(to: tmp, options: .atomic)
            if fm.fileExists(atPath: url.path) {
                // ⚠️ 必须是**单步**原子替换。原先这里写的是 `removeItem(url)` + `moveItem(tmp→url)`
                // 两步，而两步之间存在一个真实的窗口：进程在这中间被杀（或断电），
                // 配置文件就**真的不在了** ——只剩 .bak 兜底，而 .bak 是上一次保存的内容，
                // 最近一次改动照样丢。`replaceItemAt` 的结果只有「旧文件」或「新文件」两种可能。
                //
                // 顺带保留那条老经验：它同样会替换 inode，所以「热重载必须监听所在目录、
                // 不能监听文件本身」的结论对这里依然成立（见本节开头的注释）。
                _ = try fm.replaceItemAt(url, withItemAt: tmp)
            } else {
                try fm.moveItem(at: tmp, to: url)
            }
        } catch {
            NSLog("[DeskIsle] 配置保存失败: %@", error.localizedDescription)
        }
    }

    // MARK: - 配置结构版本与迁移

    /// 当前配置结构版本。
    ///
    /// **每次改动配置结构（新增必填字段、改变字段语义、字段搬家）都要 +1**，
    /// 并在 `migrate()` 里补一条 `from < N` 的升级分支。
    /// 在此之前只能靠「某字段是否存在」猜版本，加一个字段就要重新猜一次。
    ///
    /// 版本历史：
    /// - **1**（隐式，无字段）：早期版本。分区坐标是全局坐标、无 `screenId`、
    ///   多显示器相关设置是单一全局键。
    /// - **2**：把「配置版本号」本身写进文件；按屏字段（`screenId`、
    ///   `topBarByScreen` / `alignModeByScreen` / `lockedByScreen`）作为**新增可选字段**引入，
    ///   读取器统一走「表为空则回退旧全局键」，因此无需搬运历史数据。
    /// - **3**：新增 `layoutPresets`（布局预设，可选字段，缺省即无预设）。
    ///   同样无需搬运数据，版本号用于标记结构演进 + 让「坏了能定位到是哪个版本改的」。
    /// - **4**：**屏标识从运行时数字 ID 换成稳定键**（`screenKey`，由 EDID 派生）。
    ///   起因是一次真实事故：`CGDirectDisplayID` 每次开机重新分配，配置里那个数字
    ///   两次开机之间可能指向另一块屏，于是启动时分区被塞进内置屏、再按内置屏重算宽高
    ///   （实测 364×1055 → 316×965）。v4 起：
    ///   - 分区的归属屏记在 `screenKey`（稳定）里，`screenId` 只作另两端兼容的镜像；
    ///   - 三张按屏表与布局预设也改用稳定键，旧数字键在迁移时按「分区坐标贴合哪块屏」换算过去。
    ///   ⚠️ 这一版的迁移**可能推迟**：屏幕集合没枚举齐时无法判断归属
    ///   （见 `migrateScreenKeys`），此时版本号留在 3，下次启动 / 屏幕变化再试。
    /// - **5**：分区增加 `createdScreenKey`（创建时所在屏）。归属 `screenKey` 可被用户
    ///   拖动改写，但创建屏只在用户标题栏拖到另一块屏时一起更新。用于挡住
    ///   「外接屏刚插上时系统挪窗 → 整批分区误挂到新屏」：发现新屏上出现
    ///   批量错挂时回滚到创建屏。缺字段时从当前 `screenKey` 补齐（幂等）。
    static let currentSchemaVersion = 5


    /// 文件里记录的版本号；没有该字段即视为 v1。
    ///
    /// ⚠️ **两个位置都要读**：mac 写在顶层 `raw["schemaVersion"]`，
    /// 而 Windows / Electron 历史上写在 `settings["schemaVersion"]`。
    /// 只读顶层的话，会把一份「其实已经是 v3」的配置当成 v1 重新迁移一遍 ——
    /// 版本语义失真，后续排查会完全对不上。
    var schemaVersion: Int {
        (raw["schemaVersion"] as? Int) ?? (settings["schemaVersion"] as? Int) ?? 1
    }

    /// 剔除配置里**已下线分区类型**的条目（当前只有 `collection` 文件收集箱）。
    ///
    /// 为什么必须在读盘时做、而不是等用户手动删：这类分区在代码里已经没有对应视图，
    /// 留着会被 `PartitionView` 落到 `default` 分支 —— 渲染出一个只有类型名的空壳；
    /// 而设置面板拿不到它的元信息，用户**自己也删不掉**。跨端互导配置时更会一路带过去。
    ///
    /// ⚠️ 这里是「从街上永久移除」而非隐藏：判断失误就等于删了用户的分区。
    /// 所以入榜前必须确认该类型的实现已在两端全部移除。
    ///
    /// **幂等**：没有可剔除项就不动手。返回是否发生了改动。
    private func dropRemovedPartitionTypes() -> Bool {
        guard let parts = raw["partitions"] as? [[String: Any]] else { return false }
        let r = RemovedPartition.droppingRemovedTypes(parts)
        guard r.dropped > 0 else { return false }
        raw["partitions"] = r.kept
        NSLog("[DeskIsle] 已剔除 %d 个已下线类型的分区（%@）",
              r.dropped, RemovedPartition.removedTypes.joined(separator: " / "))
        return true
    }

    /// 把「被另两端放进 `settings` 的顶层字段」搬回顶层，并清掉已被取代的旧键名别名。
    ///
    /// 为什么需要：`schemaVersion` / `layoutPresets` 在 mac 是**顶层**字段，
    /// 而 Windows / Electron 把它们写在 `settings` 里。两个位置长期并存，
    /// 文件里就等于有「两个版本的真相」—— 每次互导都会触发一次假迁移，极难排查。
    ///
    /// **幂等**：搬完就把 `settings` 里那份删掉，再跑一次什么都不做。
    /// 返回是否发生了改动（调用方据此决定是否立刻落盘）。
    private func normalizeKeyLocations() -> Bool {
        var r = raw
        var st = (r["settings"] as? [String: Any]) ?? [:]
        var changed = false

        // 1) schemaVersion / layoutPresets：settings → 顶层
        for key in ["schemaVersion", "layoutPresets"] {
            if r[key] == nil, let v = st[key] {
                r[key] = v              // 顶层还没有 → 搬上去
                st.removeValue(forKey: key)
                changed = true
            } else if r[key] != nil, st[key] != nil {
                st.removeValue(forKey: key)   // 顶层已有权威值 → 丢掉 settings 里的副本
                changed = true
            }
        }

        // 2) 旧热键键名：规范键存在时清掉别名，避免文件里留下两份互相矛盾的设置
        //    （读取侧本来就是「规范键优先」，这里只是把冗余清干净）
        for (canonical, legacy) in [("globalShortcut", "globalHotkey"),
                                    ("searchShortcut", "searchHotkey")] {
            if st[canonical] != nil, st[legacy] != nil {
                st.removeValue(forKey: legacy)
                changed = true
            }
        }

        if changed {
            r["settings"] = st
            raw = r
        }
        return changed
    }


    /// 全局「显示/隐藏」热键的持久化值。
    /// **兼容旧键名** `globalHotkey` —— Windows 历史上用的就是它。
    /// 不兼容的话，「在 Windows 上自定义的热键」导入 mac 后会被静默忽略、退回默认键。
    var globalShortcutPersisted: String? {
        (settings["globalShortcut"] as? String) ?? (settings["globalHotkey"] as? String)
    }

    /// 全局搜索热键的持久化值（同上，兼容 `searchHotkey`）。
    var searchShortcutPersisted: String? {
        (settings["searchShortcut"] as? String) ?? (settings["searchHotkey"] as? String)
    }

    /// 本次加载是否发生过结构迁移（调用方据此决定是否立刻落盘一次）。
    private(set) var didMigrate = false

    /// 把旧版本配置补齐到当前版本。返回是否发生了改动。
    @discardableResult
    private func migrate() -> Bool {
        let from = schemaVersion
        guard from < Self.currentSchemaVersion else { return false }

        var r = raw
        var notes: [String] = []
        var completed = true

        if from < 2 {
            // v1 → v2：只是登记版本号。
            // 这一版引入的按屏字段全部是**可选**的，各自的读取器在「按屏表为空」时
            // 自动回退到旧全局键（见 `screenFlag(_:legacyKey:_:default:)`），
            // 因此这里不搬运数据 —— 迁移必须是幂等且不丢字段的。
            notes.append("登记 schemaVersion；按屏字段交由读取器兼容回退")
        }

        if from < 3 {
            // v2 → v3：`layoutPresets` 是可选的新字段，没有预设时保持「字段不存在」
            // （而不是写一个空数组进文件），避免给不用该功能的用户凭空加噪音。
            notes.append("布局预设字段就绪（无预置数据）")
        }

        if from < 4 {
            // v3 → v4：屏标识改用稳定键（见 `currentSchemaVersion` 的注释）。
            let m = Self.migrateScreenKeys(in: &r, screens: liveScreenGeometries())
            completed = m.complete
            notes.append(m.complete
                         ? "屏归属改用稳定键（分区 screenKey / 按屏表 / 布局预设）"
                         : "屏归属改用稳定键：屏幕集合未枚举齐，\(m.pending) 个分区留待下次再判")
        }

        if from < 5 {
            // v4 → v5：补齐 createdScreenKey。不依赖屏幕枚举，从现有 screenKey 种子即可。
            let n = Self.seedCreatedScreenKeys(in: &r)
            notes.append(n > 0
                         ? "分区补齐 createdScreenKey（\(n) 个）"
                         : "createdScreenKey 字段就绪（无需补齐）")
        }

        // ⚠️ 没能全部定案时**不抬版本号**：下次启动 / 屏幕变化会再跑一遍这条分支，
        // 等外接屏枚举出来再判。若此时硬写 4，那些没定案的分区就永远停在数字 ID 上，
        // 下一轮重启照样漂 —— 这正是要修的那个 bug。
        r["schemaVersion"] = completed ? Self.currentSchemaVersion : from
        raw = r
        NSLog("[DeskIsle] 配置结构迁移 v%d → v%d：%@",
              from, completed ? Self.currentSchemaVersion : from, notes.joined(separator: "；"))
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


    // MARK: - 历史快照（滚动备份）

    /// 历史快照保留份数
    private let historyKeepCount = 20
    /// 相邻两次快照的最小间隔（秒）：拖动分区、连续调设置会高频保存，
    /// 没有这个闸门会把 20 份名额瞬间用完。
    private let historyMinInterval: TimeInterval = 60
    private var lastHistoryAt = Date.distantPast

    /// 快照目录（与配置同级的 `history/`）
    var historyDirectory: URL {
        url.deletingLastPathComponent().appendingPathComponent("history", isDirectory: true)
    }

    /// 把当前磁盘上的配置复制一份进历史目录。写新内容**之前**调用，
    /// 因此快照内容永远是「上一次已知可用的状态」。
    private func pushHistorySnapshot(force: Bool = false) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return }
        let now = Date()
        guard ConfigHistory.shouldSnapshot(now: now,
                                           lastHistoryAt: lastHistoryAt,
                                           minInterval: historyMinInterval,
                                           force: force) else { return }
        lastHistoryAt = now

        try? fm.createDirectory(at: historyDirectory, withIntermediateDirectories: true)
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        let base = fmt.string(from: now)
        // 同一秒内撞名时逐层加后缀：直接 `copyItem` 到已存在的目标会走 `try?` 静默失败，
        // 结果是「旧配置已经被覆盖、可回滚的那一版却没写成」，且没有任何报错。
        var index = 0
        var dest = historyDirectory.appendingPathComponent(
            ConfigHistory.snapshotFileName(base: base, collisionIndex: index))
        while fm.fileExists(atPath: dest.path) {
            index += 1
            dest = historyDirectory.appendingPathComponent(
                ConfigHistory.snapshotFileName(base: base, collisionIndex: index))
        }
        try? fm.copyItem(at: url, to: dest)
        pruneHistory()
    }

    /// 只保留最近 `historyKeepCount` 份（按文件名倒序，文件名是零填充时间戳，可直接比较）。
    private func pruneHistory() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: historyDirectory,
                                                      includingPropertiesForKeys: nil)
            .filter({ $0.pathExtension == "json" })
            .sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) else { return }
        for stale in files.dropFirst(historyKeepCount) {
            try? fm.removeItem(at: stale)
        }
    }

    /// 可用的历史快照，按时间**倒序**（最新的在前）。
    func availableHistory() -> [URL] {
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(at: historyDirectory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// UI 关心的变更：会触发 SwiftUI 重渲染。
    func updateUI(_ mutate: (inout [String: Any]) -> Void) {
        var r = raw
        mutate(&r)
        raw = r
        revision += 1
        // 待办内容可能在任意一次 updateUI 里被改写（增删改 / 完成 / 改到期日）。
        // 整体作废最省心，代价只是下一次 body 重算一次。
        todoBadgeInfo.removeAll()
        todoBadgeAt.removeAll()
    }

    /// 静默变更（如拖动位置）：不触发重渲染。
    func updateQuiet(_ mutate: (inout [String: Any]) -> Void) {
        var r = raw
        mutate(&r)
        raw = r
    }

    // MARK: - 访问器

    var partitions: [[String: Any]] { raw["partitions"] as? [[String: Any]] ?? [] }
    var settings: [String: Any] { raw["settings"] as? [String: Any] ?? [:] }

    var showTopBar: Bool { (settings["showTopBar"] as? Bool) ?? true }
    /// 「顶部横向排序」的最大列数。
    ///
    /// ⚠️⚠️ `[4, 6]` 与默认 **5** 是**三端硬约束**，mac 是这里的**功能基线**：
    /// - Windows `Models/Config.cs` 的 `MaxColumns` 写明「必须与 macOS `Config.maxColumns`
    ///   / Electron **完全一致**（4~6，默认 5）。⚠️ 那里曾经是 `Clamp(x, 4, 8)`，
    ///   跨端导入同一份备份会得到两种布局。
    /// - `scripts/crosscheck/csharp-crosscheck.py` 的对拍也按此范围校验。
    ///
    /// 列数是**所有列式布局（top/left/right）的共同输入**，改这里会静默改变
    /// 跨端导入的备份在三端各自排成什么样，所以动它之前先想清楚。
    var maxColumns: Int { min(6, max(4, (settings["maxColumns"] as? Int) ?? 5)) }

    /// 分区密码空闲自动锁时长（分钟）：0 = 关闭空闲锁（锁屏/睡眠仍立即锁）。
    /// 只认关闭 / 2 / 3 / 5，外部手改的非法值（含已下线的 10）由纯函数归一为默认 2（与 Windows 同源）。
    var passcodeAutoLockMinutes: Int {
        PasscodeAutoLock.normalize((settings["passcodeAutoLockMinutes"] as? Int) ?? PasscodeAutoLock.defaultMinutes)
    }

    /// 横排列高方向 —— **只影响「顶部横向排序」（top）**：
    /// `leftToRight` = 左侧最高、向右依次递减或相等；`rightToLeft` = 右侧最高、向左依次递减或相等。
    ///
    /// 默认 `leftToRight`。读取时对未知值回退到默认，老配置无需迁移。
    var topHeightOrder: String {
        let v = (settings["topHeightOrder"] as? String) ?? "leftToRight"
        return v == "rightToLeft" ? "rightToLeft" : "leftToRight"
    }

    var partitionWidthMode: String { (settings["partitionWidthMode"] as? String) ?? "auto" }
    /// 固定宽度模式下，每个分区的目标宽度。
    ///
    /// ⚠️ 默认 **280** 是三端共享值，同一个数字还写在：
    /// `windows/.../Services/LayoutEngine.cs` 的 `DefaultPartitionWidth`、
    /// `scripts/crosscheck/csharp-crosscheck.py` 的 `DEFAULT_PARTITION_WIDTH`、
    /// 以及 Windows `Models/Config.cs` 的兜底。改任一处都要同步其余。
    ///
    /// ⚠️⚠️ 它与 `PartitionMetrics.autoColumnWidth(minimum: 200)` 里的 **200** 是两套下限：
    /// 这个 280 管「固定宽度模式」，那个 200 管「自动宽度模式的最小可读宽度」。
    /// 用户在设置面板切模式时看到的是两套规则，**不要试图把 200 也提到 280** ——
    /// 那会让窄屏上自适应算不出足够放得下标题的宽度。
    var customPartitionWidth: CGFloat { CGFloat((settings["customPartitionWidth"] as? Double) ?? Double((settings["customPartitionWidth"] as? Int) ?? 280)) }
    var defaultPartitionHeight: CGFloat {
        let val = CGFloat((settings["defaultPartitionHeight"] as? Double) ?? Double((settings["defaultPartitionHeight"] as? Int) ?? 200))
        return max(140.0, val)
    }

    /// 分区最小高度（全局）：**新建分区**的初始高度、**自适应高度**算出的高度都不会低于它。
    ///
    /// 未显式设置时**跟随 `defaultPartitionHeight`**（默认 200）：
    /// 一是老配置无需迁移、升级后行为不变，二是符合「默认与分区默认高度一致」的预期 ——
    /// 用户改「默认高度」而从未碰过这一项时，下限跟着走。
    /// 一旦用户显式设定过，就以设定值为准，不再随默认高度变化。
    /// 硬下限同样取 140（与默认高度的可输入下限一致），避免把分区压得只剩标题栏。
    var minPartitionHeight: CGFloat {
        if let d = settings["minPartitionHeight"] as? Double { return max(140.0, CGFloat(d)) }
        if let i = settings["minPartitionHeight"] as? Int { return max(140.0, CGFloat(i)) }
        return defaultPartitionHeight
    }

    /// 分区背景不透明度（全局，滑动可调）：
    /// 0 = 最通透（仅保留系统毛玻璃层），1 = 深色实底。
    /// 默认 0.10 —— 与历史上写死的遮罩值一致，老配置升级后视觉不变。
    var partitionBgOpacity: Double {
        guard let v = settings["partitionBgOpacity"] as? Double else { return 0.10 }
        return min(1.0, max(0.0, v))
    }
    var hasPinned: Bool { partitions.contains { ($0["isAlwaysOnTop"] as? Bool) == true } }

    func index(of id: String) -> Int? { partitions.firstIndex { ($0["id"] as? String) == id } }
    func partition(_ id: String) -> [String: Any]? { index(of: id).flatMap { partitions[$0] } }

    // MARK: - 按显示器的状态（多显示器）

    /// 分区所属显示器（`CGDirectDisplayID`）。
    /// 配置里的 x/y 是**相对这块屏幕**左上原点的坐标；旧配置无此字段时返回 nil（调用方回退到参考屏）。
    func screenId(of id: String) -> CGDirectDisplayID? {
        guard let p = partition(id) else { return nil }
        if let v = p["screenId"] as? Int { return CGDirectDisplayID(truncatingIfNeeded: v) }
        if let v = p["screenId"] as? NSNumber { return CGDirectDisplayID(truncating: v) }
        if let v = p["screenId"] as? Double { return CGDirectDisplayID(v) }
        return nil
    }

    /// 分区所属显示器的**稳定键**（EDID 派生，重启/插拔不变）。
    /// 老格式（只有数字 `screenId`）返回 nil —— 由 `ensureScreenKeys()` 在屏幕枚举齐后补齐。
    func screenKey(of id: String) -> String? {
        guard let k = partition(id)?["screenKey"] as? String, !k.isEmpty else { return nil }
        return k
    }

    /// 分区**创建时所在屏**的稳定键。自动路径不得改写；仅用户标题栏拖到另一块屏时
    /// 与 `screenKey` 一并更新（见 `AppDelegate.panelDidMove`）。
    func createdScreenKey(of id: String) -> String? {
        guard let k = partition(id)?["createdScreenKey"] as? String, !k.isEmpty else { return nil }
        return k
    }

    /// 读「按屏表」里属于某块屏的值：**稳定键优先，旧数字键回退**。
    ///
    /// 回退的必要性：迁移可能被推迟（屏幕没枚举齐），或在另一台机器上还没跑过 v4。
    /// 回退的风险：那个数字此刻可能属于另一块屏 —— 所以写入侧**一律只写稳定键**，
    /// 让旧数字键随着迁移逐步消失。
    private func screenTableValue(_ key: String, _ sid: CGDirectDisplayID) -> Any? {
        guard let table = settings[key] as? [String: Any] else { return nil }
        if let v = table[stableKeyForDisplay(sid)] { return v }
        return table[String(sid)]
    }

    /// 写「按屏表」：只写稳定键。
    private func setScreenTableValue(_ key: String, _ sid: CGDirectDisplayID, _ value: Any) {
        updateUI { raw in
            var s = raw["settings"] as? [String: Any] ?? [:]
            var table = s[key] as? [String: Any] ?? [:]
            table[stableKeyForDisplay(sid)] = value
            s[key] = table
            raw["settings"] = s
        }
    }

    /// 指定显示器的对齐模式。
    /// 优先读「按屏表」`alignModeByScreen`；未设置时回退到全局 `alignMode`（兼容旧配置），默认 `top`。
    func alignMode(forScreen sid: CGDirectDisplayID) -> String {
        if let v = screenTableValue("alignModeByScreen", sid) as? String, !v.isEmpty {
            return LayoutEngine.normalizedAlignMode(v)
        }
        let legacy = (settings["alignMode"] as? String) ?? "top"
        // ⚠️ 曾经的第四种 "grid"（网格平铺）已下线：
        // 老配置里如果存着它，这里统一翻译成 top，UI 才会正确高亮「顶部横向排序」。
        return LayoutEngine.normalizedAlignMode(legacy)
    }

    /// 通用：读「按屏布尔表」。
    /// 表为空时回退到旧版全局开关（自然完成旧配置迁移）；表非空后逐屏独立，未设置的屏取 `defaultValue`。
    private func screenFlag(_ key: String, legacyKey: String, _ sid: CGDirectDisplayID,
                           default defaultValue: Bool) -> Bool {
        if let table = settings[key] as? [String: Any], !table.isEmpty {
            return (screenTableValue(key, sid) as? Bool) ?? defaultValue
        }
        return (settings[legacyKey] as? Bool) ?? defaultValue
    }

    /// 通用：写「按屏布尔表」（同时更新旧版全局键，供降级使用）。
    private func setScreenFlag(_ key: String, legacyKey: String, _ sid: CGDirectDisplayID, _ on: Bool) {
        updateUI { raw in
            var s = raw["settings"] as? [String: Any] ?? [:]
            s[legacyKey] = on
            var table = s[key] as? [String: Any] ?? [:]
            table[self.stableKeyForDisplay(sid)] = on
            s[key] = table
            raw["settings"] = s
        }
    }

    /// 指定显示器上的分区是否被「锁定分区位置」（全局锁按屏独立）。
    func isScreenLocked(_ sid: CGDirectDisplayID) -> Bool {
        screenFlag("lockedByScreen", legacyKey: "isLayoutLocked", sid, default: false)
    }

    /// 切换指定显示器上分区的全局锁定。
    func setScreenLocked(_ sid: CGDirectDisplayID, _ locked: Bool) {
        setScreenFlag("lockedByScreen", legacyKey: "isLayoutLocked", sid, locked)
    }

    /// 指定显示器是否显示顶部导航栏。
    func showTopBar(forScreen sid: CGDirectDisplayID) -> Bool {
        screenFlag("topBarByScreen", legacyKey: "showTopBar", sid, default: true)
    }

    /// 设置指定显示器是否显示顶部导航栏。
    func setShowTopBar(_ on: Bool, forScreen sid: CGDirectDisplayID) {
        setScreenFlag("topBarByScreen", legacyKey: "showTopBar", sid, on)
    }

    /// 记录某显示器的对齐模式。
    /// 同时更新全局 `alignMode`：新接入的显示器、以及旧版本读写时都能拿到一个合理默认值。
    func setAlignMode(_ mode: String, forScreen sid: CGDirectDisplayID) {
        updateUI { raw in
            var s = raw["settings"] as? [String: Any] ?? [:]
            s["alignMode"] = mode
            var table = s["alignModeByScreen"] as? [String: Any] ?? [:]
            table[self.stableKeyForDisplay(sid)] = mode
            s["alignModeByScreen"] = table
            raw["settings"] = s
        }
    }

    // MARK: - 布局预设

    /// 全部布局预设（跨所有显示器）。
    /// 解析失败的条目（字段缺失、手改配置改坏）静默跳过，不影响其余预设。
    var allLayoutPresets: [LayoutPreset] {
        (raw["layoutPresets"] as? [[String: Any]] ?? []).compactMap { LayoutPreset(dict: $0) }
    }

    /// 指定显示器上的布局预设，按保存时间倒序（最近存的排最前）。
    func layoutPresets(forScreen sid: CGDirectDisplayID) -> [LayoutPreset] {
        let key = stableKeyForDisplay(sid)
        return allLayoutPresets
            .filter { $0.screenKey == key || ($0.screenKey == nil && $0.screenID == sid) }
            .sorted { $0.savedAt > $1.savedAt }
    }

    // MARK: - 每屏上次逻辑分辨率（物理缩放换算基线）

    /// 读取该屏上次落盘的逻辑宽高（点）。没有记录则 nil。
    func logicalSize(forScreen sid: CGDirectDisplayID) -> (width: Double, height: Double)? {
        guard let dict = screenTableValue("logicalSizeByScreen", sid) as? [String: Any] else { return nil }
        let w = Self.num(dict["width"])
        let h = Self.num(dict["height"])
        guard w > 0.5, h > 0.5 else { return nil }
        return (w, h)
    }

    /// 按稳定键读取（启动时还没 displayID→屏映射时也可用）。
    func logicalSize(forScreenKey key: String) -> (width: Double, height: Double)? {
        guard !key.isEmpty else { return nil }
        guard let table = settings["logicalSizeByScreen"] as? [String: Any],
              let dict = table[key] as? [String: Any] else { return nil }
        let w = Self.num(dict["width"])
        let h = Self.num(dict["height"])
        guard w > 0.5, h > 0.5 else { return nil }
        return (w, h)
    }

    /// 记录该屏当前逻辑宽高，供下次同屏换档时做物理毫米换算。
    /// 系统路径写入：用 `updateQuiet`，避免 heal 时整表重渲染。
    func setLogicalSize(width: Double, height: Double, forScreen sid: CGDirectDisplayID) {
        guard width > 0.5, height > 0.5 else { return }
        let key = stableKeyForDisplay(sid)
        updateQuiet { raw in
            var s = raw["settings"] as? [String: Any] ?? [:]
            var table = s["logicalSizeByScreen"] as? [String: Any] ?? [:]
            table[key] = [
                "width": Int(width.rounded()),
                "height": Int(height.rounded())
            ]
            s["logicalSizeByScreen"] = table
            raw["settings"] = s
        }
    }

    /// 新增或覆盖一条预设（同名同屏视为覆盖 —— 「用当前布局更新」走的就是这条）。
    func saveLayoutPreset(_ preset: LayoutPreset) {
        updateUI { raw in
            var list = (raw["layoutPresets"] as? [[String: Any]] ?? [])
                .filter { ($0["name"] as? String) != preset.name
                          || !Self.sameScreen($0, as: preset) }
            list.append(preset.dict)
            raw["layoutPresets"] = list
        }
    }

    func deleteLayoutPreset(named name: String, onScreen sid: CGDirectDisplayID) {
        updateUI { raw in
            var list = raw["layoutPresets"] as? [[String: Any]] ?? []
            list.removeAll { ($0["name"] as? String) == name
                             && (($0["screenKey"] as? String) == self.stableKeyForDisplay(sid)
                                 || ($0["screenKey"] == nil && Self.num($0["screenId"]) == Double(sid))) }
            if list.isEmpty { raw.removeValue(forKey: "layoutPresets") }
            else { raw["layoutPresets"] = list }
        }
    }

    /// 预设与「待写入的这条」是否属于同一块屏。
    /// 稳定键优先；老格式只有数字 `screenId` 时退回按数字比。
    private static func sameScreen(_ dict: [String: Any], as preset: LayoutPreset) -> Bool {
        let stored = dict["screenKey"] as? String
        if let stored, let incoming = preset.screenKey { return stored == incoming }
        return num(dict["screenId"]) == Double(preset.screenID)
    }


    // MARK: - 字段取值辅助

    static func num(_ v: Any?) -> Double {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let n = v as? NSNumber { return n.doubleValue }
        return 0
    }
    static func str(_ v: Any?) -> String? { v as? String }
    static func bool(_ v: Any?) -> Bool { (v as? Bool) ?? false }

    func num(_ key: String, of id: String) -> Double {
        guard let p = partition(id) else { return 0 }
        return Self.num(p[key])
    }
    func str(_ key: String, of id: String) -> String? {
        guard let p = partition(id) else { return nil }
        return Self.str(p[key])
    }
    func bool(_ key: String, of id: String) -> Bool {
        guard let p = partition(id) else { return false }
        return Self.bool(p[key])
    }
    func style(_ key: String, of id: String, default d: Double) -> Double {
        guard let p = partition(id), let st = p["style"] as? [String: Any], let v = st[key] else { return d }
        return Self.num(v)
    }
    func styleStr(_ key: String, of id: String, default d: String) -> String {
        guard let p = partition(id), let st = p["style"] as? [String: Any], let v = Self.str(st[key]) else { return d }
        return v
    }

    /// 分区里可写进 `style` 的样式键（其余键写在分区根层）。
    static let styleKeys: Set<String> = ["blurAmount", "borderRadius", "bgColor", "bgOpacity", "headerColor", "textColor"]

    // MARK: - 视图侧缓存（徽标计数）

    /// 标题栏徽标计数的缓存。
    ///
    /// **为什么必须缓存**：`badgeCount` 是在 **SwiftUI body 里**求值的
    /// （`PartitionView.header` 属于 `body`，且折叠态也照样渲染 header），
    /// 而 `config` 是全局 `@ObservedObject` —— 任何 `updateUI` 都会让**所有**分区重算 body。
    /// 不缓存的话，「在便签里敲一个字」就等于「每个 portal 分区各列一次目录」，
    /// 映射到大目录（数千条）时输入会立刻发黏。
    ///
    /// 失效 / 更新走两路：
    /// 1. **扫描写回**：列表扫完后 `storeBadgeCount` 直接记下可见条目数。
    ///    不要先清缓存再等 body 重算 —— 那会在主线程把同一个目录再列一遍。
    /// 2. **兜底 TTL**：折叠分区不参与目录监视。过期后先交还旧数字，
    ///    重新计数放到后台，避免在 SwiftUI body 里 `contentsOfDirectory`。
    private var badgeCounts: [String: Int] = [:]
    private var badgeCountedAt: [String: Date] = [:]
    /// todo 徽标（已完成/总数 + 过期）比 portal 便宜，但 SwiftUI body 每次都会问；
    /// 缓存下来，配置一变就整体作废，跨零点再由短 TTL 兜底刷新。
    private var todoBadgeInfo: [String: BadgeInfo] = [:]
    private var todoBadgeAt: [String: Date] = [:]
    private static let todoBadgeTTL: TimeInterval = 60
    /// 已经在后台重数、还没写回的分区。避免每次 body 都再排一次。
    private var badgeRefreshQueued: Set<String> = []
    private static let badgeFallbackTTL: TimeInterval = 5

    /// 目录变化后立刻作废该分区的徽标缓存（由 `FolderWatcher` 回调驱动）。
    ///
    /// ⚠️ **必须连带递增 `revision`**：只清缓存是没用的 ——
    /// `badgeCount` 是在 `body` 里求值的，而 `PartitionView` 只在 `revision` 变化时
    /// 才重算 body。缓存清了却不重画，界面上的数字就永远停在旧值上。
    /// 实测症状：`work` 分区磁盘上只有 10 项，徽标一直显示 11（几分钟都不动），
    /// 一直到用户碰了什么会触发 `updateUI` 的操作才自己纠正过来。
    func invalidateBadge(_ id: String) {
        badgeCounts.removeValue(forKey: id)
        badgeCountedAt.removeValue(forKey: id)
        revision += 1
    }

    /// portal 徽标该去数**哪个目录**：由 AppDelegate 注入（正在浏览子目录时 = 那个子目录）。
    ///
    /// 徽标压在列表正上方，两者必须是同一个数。数「配置里的根目录」时，
    /// 用户一进子目录就会出现「上面写 10、下面列 3 个」。
    /// 未注入时回退到根目录（单测 / 早期启动阶段）。
    var portalCountPath: ((_ id: String) -> String)?

    /// 整份配置被替换后作废**全部**视图侧缓存（并清掉已删分区的残留）。
    ///
    /// 必须显式调用，因为这类替换会一次性换掉全部数据：
    /// 启动加载、外部改写后的热重载、**导入配置备份**、**恢复历史快照**、删除分区。
    /// 漏掉的话界面会继续显示替换之前的旧数字（缓存键没变 → 命中旧缓存）。
    func invalidateAllViewCaches() {
        badgeCounts.removeAll()
        badgeCountedAt.removeAll()
        todoBadgeInfo.removeAll()
        todoBadgeAt.removeAll()
        badgeRefreshQueued.removeAll()
    }

    /// 把一次**已经扫完**的可见条目数写进徽标缓存。
    ///
    /// 数字没变只刷新时间戳，不递增 `revision`：目录轮询经常扫出同一份列表，
    /// 每次都让所有分区重算 body 没有意义。数字变了才重画，标题栏才会换成新数字。
    func storeBadgeCount(_ id: String, _ count: Int) {
        let previous = badgeCounts[id]
        badgeCounts[id] = count
        badgeCountedAt[id] = Date()
        badgeRefreshQueued.remove(id)
        if previous != count { revision += 1 }
    }

    /// 标题栏徽标展示模型
    struct BadgeInfo {
        let text: String
        let isAllDone: Bool
        /// 有未完成且已过期的待办。门户徽标恒为 false。
        var hasOverdue: Bool = false
    }

    /// 标题栏文件数徽标（notes 不显示）。
    ///
    /// portal 走缓存（原因见上）；todo 直接数内存里的数组，没有 IO。
    func badgeCount(of id: String) -> Int? {
        switch str("type", of: id) ?? "" {
        case "portal":
            if let cached = badgeCounts[id] {
                if let at = badgeCountedAt[id],
                   Date().timeIntervalSince(at) >= Self.badgeFallbackTTL {
                    scheduleBadgeRefresh(id)
                }
                return cached
            }
            // 还没有任何数字（分区刚出现、或整份缓存被清掉）。
            // 这一次同步数，标题栏才能在第一帧就有字；之后都走扫描写回或后台刷新。
            let n = countDirectoryEntries(of: id)
            badgeCounts[id] = n
            badgeCountedAt[id] = Date()
            return n
        case "todo":
            return todos(of: id).filter { !$0.completed }.count
        default:
            return nil
        }
    }

    /// 标题栏徽标完整展示信息（支持 todo 的「已完成/总数」及全完成标记）
    func badgeInfo(of id: String) -> BadgeInfo? {
        switch str("type", of: id) ?? "" {
        case "portal":
            if let count = badgeCount(of: id) {
                return BadgeInfo(text: "\(count)", isAllDone: false)
            }
            return nil
        case "todo":
            let now = Date()
            if let cached = todoBadgeInfo[id], let at = todoBadgeAt[id],
               now.timeIntervalSince(at) < Self.todoBadgeTTL {
                return cached
            }
            let list = todos(of: id)
            guard !list.isEmpty else {
                todoBadgeInfo.removeValue(forKey: id)
                todoBadgeAt.removeValue(forKey: id)
                return nil
            }
            let done = list.filter(\.completed).count
            let total = list.count
            let overdue = list.contains { !$0.completed && TodoDue.isOverdue($0.due) }
            let info = BadgeInfo(text: "\(done)/\(total)",
                                 isAllDone: done == total && total > 0,
                                 hasOverdue: overdue)
            todoBadgeInfo[id] = info
            todoBadgeAt[id] = now
            return info
        default:
            return nil
        }
    }

    /// 缓存过期时在后台重数。body 先继续显示旧数字。
    ///
    /// 路径在主线程取好再丢到后台：`portalCountPath` 读的是 AppDelegate 的浏览记录。
    /// 写回前再对一次路径，避免「数的是子目录、用户已经返回根目录」把旧结果盖上去。
    private func scheduleBadgeRefresh(_ id: String) {
        guard badgeRefreshQueued.insert(id).inserted else { return }
        let path = portalCountPath?(id) ?? (str("folderPath", of: id) ?? "")
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let n = DirectoryScan.visibleCount(in: path)
            DispatchQueue.main.async {
                guard let self else { return }
                self.badgeRefreshQueued.remove(id)
                let current = self.portalCountPath?(id) ?? (self.str("folderPath", of: id) ?? "")
                guard current == path else { return }
                self.storeBadgeCount(id, n)
            }
        }
    }

    /// 真正去列目录的那一步。
    /// ⚠️ 只应被 `badgeCount` 的**冷缓存**调用 —— 千万别在每次 body 上直接调它。
    ///
    /// 口径走 `DirectoryScan`（与网格列表、自适应高度同一份），
    /// 别在这里再写一遍 `.filter { !$0.hasPrefix(".") }` —— 那就是分叉的开始。
    private func countDirectoryEntries(of id: String) -> Int {
        guard str("type", of: id) == "portal" else { return 0 }
        let path = portalCountPath?(id) ?? (str("folderPath", of: id) ?? "")
        return DirectoryScan.visibleCount(in: path)
    }

}

/// 待办条目视图模型。
struct TodoVM: Identifiable {
    let id: String
    let text: String
    let completed: Bool
    let priority: String
    /// `yyyy-MM-dd`。没有这个键的旧条目就是没日期。
    let due: String?
}

extension Config {
    func todos(of id: String) -> [TodoVM] {
        guard let p = partition(id), let arr = p["todos"] as? [[String: Any]] else { return [] }
        return arr.map {
            TodoVM(id: ($0["id"] as? String) ?? UUID().uuidString,
                   text: ($0["text"] as? String) ?? "",
                   completed: ($0["completed"] as? Bool) ?? false,
                   priority: ($0["priority"] as? String) ?? "medium",
                   due: $0["due"] as? String)
        }
    }
}
