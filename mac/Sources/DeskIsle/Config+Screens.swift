import Foundation
import Combine
import CoreGraphics
import DeskIsleCore
import DeskIsleLayout   // LayoutEngine.normalizedAlignMode：排列模式归一化

extension Config {
    // MARK: - 注入：屏幕环境

    /// 确保配置所在目录存在。
    /// ⚠️ 必须显式创建：`~/Library/Application Support/deskisle/` 在首次运行时并不存在，
    /// 而 `Data.write(to:)` 不会自动建目录 —— 缺了这一步保存会**静默失败**，
    /// 表现为「分区能用、重启后全部消失」。
    func ensureDirectory() {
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
        // 整份配置换掉了：视图侧缓存（徽标计数等）必须全部作废，
        // 否则热重载、恢复历史快照之后界面还显示换掉之前的内容。
        invalidateAllViewCaches()
        didMigrate = migrate() || moved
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
        if schemaVersion != Self.currentSchemaVersion {
            raw["schemaVersion"] = Self.currentSchemaVersion
        }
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
    func screenTableValue(_ key: String, _ sid: CGDirectDisplayID) -> Any? {
        guard let table = settings[key] as? [String: Any] else { return nil }
        if let v = table[stableKeyForDisplay(sid)] { return v }
        return table[String(sid)]
    }

    /// 指定显示器的对齐模式。只读 `alignModeByScreen`，未设置时为 `top`。
    func alignMode(forScreen sid: CGDirectDisplayID) -> String {
        if let v = screenTableValue("alignModeByScreen", sid) as? String, !v.isEmpty {
            return LayoutEngine.normalizedAlignMode(v)
        }
        return LayoutEngine.normalizedAlignMode("top")
    }

    /// 读「按屏布尔表」。表为空或这块屏没写时取 `defaultValue`。
    func screenFlag(_ key: String, _ sid: CGDirectDisplayID, default defaultValue: Bool) -> Bool {
        guard let table = settings[key] as? [String: Any], !table.isEmpty else { return defaultValue }
        return (screenTableValue(key, sid) as? Bool) ?? defaultValue
    }

    /// 写「按屏布尔表」。
    func setScreenFlag(_ key: String, _ sid: CGDirectDisplayID, _ on: Bool) {
        updateUI { raw in
            var s = raw["settings"] as? [String: Any] ?? [:]
            var table = s[key] as? [String: Any] ?? [:]
            table[self.stableKeyForDisplay(sid)] = on
            s[key] = table
            raw["settings"] = s
        }
    }

    /// 指定显示器上的分区是否被「锁定分区位置」。
    func isScreenLocked(_ sid: CGDirectDisplayID) -> Bool {
        screenFlag("lockedByScreen", sid, default: false)
    }

    /// 切换指定显示器上分区的锁定。
    func setScreenLocked(_ sid: CGDirectDisplayID, _ locked: Bool) {
        setScreenFlag("lockedByScreen", sid, locked)
    }

    /// 主屏是否显示顶部导航栏。副屏永远不显示，布局按「顶栏隐藏」留边距。
    /// `CGMainDisplayID` 是菜单栏所在屏，不随焦点漂移。
    func showTopBar(forScreen sid: CGDirectDisplayID) -> Bool {
        guard sid == CGMainDisplayID() else { return false }
        return screenFlag("topBarByScreen", sid, default: true)
    }

    /// 设置指定显示器是否显示顶部导航栏。
    func setShowTopBar(_ on: Bool, forScreen sid: CGDirectDisplayID) {
        setScreenFlag("topBarByScreen", sid, on)
    }

    /// 记录某显示器的对齐模式，写入 `alignModeByScreen`。
    func setAlignMode(_ mode: String, forScreen sid: CGDirectDisplayID) {
        updateUI { raw in
            var s = raw["settings"] as? [String: Any] ?? [:]
            var table = s["alignModeByScreen"] as? [String: Any] ?? [:]
            table[self.stableKeyForDisplay(sid)] = mode
            s["alignModeByScreen"] = table
            raw["settings"] = s
        }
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
    static func sameScreen(_ dict: [String: Any], as preset: LayoutPreset) -> Bool {
        let stored = dict["screenKey"] as? String
        if let stored, let incoming = preset.screenKey { return stored == incoming }
        return num(dict["screenId"]) == Double(preset.screenID)
    }


}
