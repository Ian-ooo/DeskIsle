import AppKit
import ApplicationServices
import Carbon
import SwiftUI
import ServiceManagement
import DeskIsleCore
import DeskIsleLayout

extension AppDelegate {
    // MARK: - 窗口构建

    /// 分区窗口的两个窗口级监听：移动（写回坐标）与失去 key（收回临时提升）。
    func addPanelObservers(_ panel: PartitionPanel) {
        NotificationCenter.default.addObserver(self, selector: #selector(panelDidMove(_:)),
                                               name: NSWindow.didMoveNotification, object: panel)
        NotificationCenter.default.addObserver(self, selector: #selector(panelDidResignKey(_:)),
                                               name: NSWindow.didResignKeyNotification, object: panel)
    }

    func removePanelObservers(_ panel: PartitionPanel) {
        NotificationCenter.default.removeObserver(self, name: NSWindow.didMoveNotification, object: panel)
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: panel)
    }


    func rebuild() {
        for p in panels { removePanelObservers(p); p.close() }
        panels.removeAll()
        for (_, tb) in topBars { tb.close() }
        topBars.removeAll()
        orphanedPartitions.removeAll()

        let fallback = referenceScreen()

        for p in config.partitions {
            guard let id = p["id"] as? String else { continue }
            // 分区优先回到它自己所属的显示器（配置里的 `screenKey`，稳定键）；
            // 归属屏不在线时临时寄放在最装得下它坐标的屏上 —— 只动窗口，不动配置。
            let home = resolveHome(forPartition: id, fallback: fallback)
            if home.orphan { orphanedPartitions.insert(id) }
            let panel = PartitionPanel(config: config, id: id, screen: home.screen)
            panels.append(panel)
            addPanelObservers(panel)
            // 寄放时按配置坐标摆会有一部分跑到屏外，这里只夹**窗口**位置。
            // 不夹的话用户可能连标题栏都摸不到，也就没法把它拖回来。
            if home.orphan {
                let w = CGFloat(config.num("width", of: id))
                let collapsed = config.bool("isCollapsed", of: id)
                let displayH: CGFloat = collapsed
                    ? PartitionMetrics.headerHeight
                    : CGFloat(config.num("height", of: id))
                var f = panel.frame
                f.size = NSSize(width: w, height: displayH)
                panel.applyFramePreservingIntent(placePreservingSize(f, on: home.screen))
            }
        }

        rebuildTopBars()

        // 重建本身就是「按当前几何摆的」—— 把此刻的屏幕 frame 登记为基线，
        // 之后 heal 靠它识别「同 ID 换分辨率」（见 `stableScreenFrames`）。
        lastObservedFrames = Dictionary(uniqueKeysWithValues: NSScreen.screens.map { ($0.displayID, $0.frame) })
        stableScreenFrames = lastObservedFrames
    }

    /// 解析分区的归属屏。
    ///
    /// - 有稳定键：键对应的屏在线 → 就是它；不在线 → 寄放（`orphan = true`）。
    /// - 没有稳定键（v3 及更早的配置，或迁移被推迟）：按运行时数字 ID 找 ——
    ///   这是旧行为，`Config.ensureScreenKeys()` 会在屏幕枚举齐后把归属补成稳定键。
    func resolveHome(forPartition id: String, fallback: NSScreen) -> (screen: NSScreen, orphan: Bool) {
        if let key = config.screenKey(of: id) {
            if let home = ScreenIdentity.screen(forKey: key) { return (home, false) }
            return (temporaryScreen(for: id, fallback: fallback), true)
        }
        if let sid = config.screenId(of: id), let s = screen(id: sid) { return (s, false) }
        return (fallback, false)
    }

    /// 归属屏不在线时，临时把分区摆在哪块屏：按「越界最少」挑（判据同迁移，见 `ScreenKeyMigration`）。
    /// 只影响这一帧的窗口位置，不进配置。
    func temporaryScreen(for id: String, fallback: NSScreen) -> NSScreen {
        let decision = ScreenKeyMigration.decide(
            x: config.num("x", of: id), y: config.num("y", of: id),
            width: config.num("width", of: id), height: config.num("height", of: id),
            preferredKey: nil,
            candidates: NSScreen.screens.map(ScreenIdentity.geometry(for:)))
        if let key = decision?.match.screen.key, let s = ScreenIdentity.screen(forKey: key) { return s }
        return fallback
    }

    /// 把一个窗口矩形夹进指定屏的可用区。**只用于寄放显示，绝不写回配置**。
    /// 把窗口挪进可见区，但**保持宽高不变**（系统插拔 / 启动 / 寄放不得压矮压窄）。
    func placePreservingSize(_ frame: NSRect, on screen: NSScreen) -> NSRect {
        let vf = screen.visibleFrame
        let o = FramePlacement.originPreservingSize(
            x: Double(frame.origin.x), y: Double(frame.origin.y),
            width: Double(frame.width), height: Double(frame.height),
            boundsX: Double(vf.minX), boundsY: Double(vf.minY),
            boundsW: Double(vf.width), boundsH: Double(vf.height))
        return NSRect(x: o.x, y: o.y, width: frame.width, height: frame.height)
    }

    /// 按配置里「屏幕相对坐标」算出分区在某块屏上的原生 frame。
    func storedFrame(of id: String, on screen: NSScreen) -> NSRect {
        let w = CGFloat(config.num("width", of: id))
        let h = CGFloat(config.num("height", of: id))
        let displayH: CGFloat = config.bool("isCollapsed", of: id) ? PartitionMetrics.headerHeight : h
        let origin = nativeOrigin(screen, x: CGFloat(config.num("x", of: id)),
                                  y: CGFloat(config.num("y", of: id)), h: displayH)
        return NSRect(origin: origin, size: NSSize(width: w, height: displayH))
    }

    /// 点尺寸 / 原点是否已与目标一致（避免无意义 setFrame 造成闪烁）。
    func framesNearlyEqual(_ a: NSRect, _ b: NSRect, epsilon: CGFloat = 0.5) -> Bool {
        FramePlacement.nearlyEqual(
            x1: Double(a.origin.x), y1: Double(a.origin.y), w1: Double(a.width), h1: Double(a.height),
            x2: Double(b.origin.x), y2: Double(b.origin.y), w2: Double(b.width), h2: Double(b.height),
            epsilon: Double(epsilon))
    }

    /// 把窗口按已保存几何摆回去（允许改宽高以覆盖 AppKit 插拔时的压缩）。不写配置。
    /// 已对齐时跳过 `setFrame`，减少同一次 heal / 延迟复原里的可见闪烁。
    @discardableResult
    func reassertStoredFrame(_ panel: PartitionPanel, on screen: NSScreen) -> Bool {
        let desired = placePreservingSize(storedFrame(of: panel.partitionID, on: screen), on: screen)
        let cur = panel.frame
        if framesNearlyEqual(cur, desired) { return false }
        NSLog("[DeskIsle] reassertStoredFrame id=%@ was=%.0fx%.0f@%.0f,%.0f -> cfg=%.0fx%.0f@%.0f,%.0f",
              panel.partitionID as NSString,
              cur.width, cur.height, cur.origin.x, cur.origin.y,
              desired.width, desired.height, desired.origin.x, desired.origin.y)
        panel.applyFramePreservingIntent(desired)
        return true
    }

    func schedulePostHealReasserts() {
        for w in postHealReassertWork { w.cancel() }
        postHealReassertWork.removeAll()
        for delay in [0.6, 1.8] as [Double] {
            let work = DispatchWorkItem { [weak self] in
                self?.reassertAllStoredFrames(reason: "post-heal+\(delay)s")
            }
            postHealReassertWork.append(work)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    func reassertAllStoredFrames(reason: String) {
        guard !isUserDraggingPartition, activeResizingID == nil else { return }
        isProgrammaticMove = true
        var n = 0
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        for panel in panels {
            let id = panel.partitionID
            if orphanedPartitions.contains(id) {
                let cur = panel.screen ?? referenceScreen()
                let w = CGFloat(config.num("width", of: id))
                let collapsed = config.bool("isCollapsed", of: id)
                let displayH: CGFloat = collapsed
                    ? PartitionMetrics.headerHeight
                    : CGFloat(config.num("height", of: id))
                var f = panel.frame
                f.size = NSSize(width: w, height: displayH)
                let placed = placePreservingSize(f, on: cur)
                if !framesNearlyEqual(panel.frame, placed) {
                    panel.applyFramePreservingIntent(placed)
                    n += 1
                }
                continue
            }
            guard let home = homeScreen(forPartition: id) else { continue }
            if reassertStoredFrame(panel, on: home) { n += 1 }
        }
        NSAnimationContext.endGrouping()
        isProgrammaticMove = false
        if n > 0 {
            NSLog("[DeskIsle] reassertAllStoredFrames(%@): restored %d panel(s)", reason as NSString, n)
        }
    }

    /// 按当前显示器集合重建顶栏：**每台显示器一个**，各自只控制本屏分区。
    func rebuildTopBars() {
        for (_, tb) in topBars { tb.close() }
        topBars.removeAll()
        // 每块显示器按其自身的显隐设置决定是否创建顶栏
        for screen in NSScreen.screens where config.showTopBar(forScreen: screen.displayID) {
            topBars[screen.displayID] = makeTopBar(for: screen)
        }
    }

    /// 用「屏幕 ID」而非 NSScreen 实例做闭包捕获：显示器插拔后旧实例会失效，
    /// 回调时按 ID 重新查找当前有效的屏幕。
    func makeTopBar(for screen: NSScreen) -> TopBarPanel {
        let sid = screen.displayID
        return TopBarPanel(screen: screen, hasPinned: config.hasPinned, config: config,
                           onToggleHide: { [weak self] in self?.toggleGhost(onScreenID: sid) },
                           onAlign: { [weak self] in self?.align(mode: $0, onScreenID: sid) },
                           onAdd: { [weak self] in self?.addPartition(onScreenID: sid) },
                           onSettings: { [weak self] in self?.openGlobalSettings() },
                           onHideTopBar: { [weak self] in self?.setTopBarVisible(false, onScreenID: sid) },
                           onQuit: { NSApp.terminate(nil) })
    }

    /// 按显示器 ID 取回当前有效的 NSScreen。
    func screen(id: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { $0.displayID == id }
    }

    /// 解析目标屏幕：显式传入的 ID 优先，否则用光标所在屏。
    func resolvedScreen(_ id: CGDirectDisplayID?) -> NSScreen {
        if let id, let s = screen(id: id) { return s }
        return activeScreen()
    }

    func showAll() {
        // 尊重各屏独立的显隐态：隐藏中的屏幕不唤出分区
        for p in panels where !config.isScreenHidden(p.screen?.displayID ?? 0) {
            p.orderFrontRegardless()
        }
        for (_, tb) in topBars { tb.orderFrontRegardless() }
        refreshHitTest()
    }

    // MARK: - 拖动落盘

    @objc func panelDidMove(_ n: Notification) {
        // hover 展开（hoverPeek）或正在缩放分区、或程序性重排移动窗口时：
        // 都不触发布局吸附与坐标覆写（程序重排的坐标已由 align 写入，且不该被吸附改写）。
        guard !isHoverPeeking && activeResizingID == nil && !isProgrammaticMove else { return }
        // 插拔 / 唤醒过渡：系统挪窗也会发 didMove —— 此时落盘或改归属都会把主屏布局写到外接屏。
        guard !isDisplayGeometryTransition else { return }
        // 必须是标题栏拖动越过阈值之后（isUserDraggingPartition）。
        // 仅靠「非 programmatic」不够：显示器排列变化时 AppKit 挪窗同样非 programmatic。
        guard isUserDraggingPartition else { return }
        guard let panel = n.object as? PartitionPanel else { return }
        let id = panel.partitionID
        // 锁定分区不写位置、不吸附
        guard !isLocked(id) else { return }
        let screen = panel.screen ?? referenceScreen()
        let f = panel.frame
        // 窗口原生坐标 → 屏幕相对坐标（左上原点）
        let topY = screen.frame.origin.y + screen.frame.height - f.origin.y - f.height
        let relX = f.origin.x - screen.frame.origin.x
        // 分区被拖到另一块显示器时，同步更新它的屏幕归属
        // （坐标本身已按 panel.screen 换算，这里只补归属，保证重启后回到正确的屏）。
        //
        // ⚠️ 这是**唯一**允许改写归属的路径：必须是用户标题栏拖动。
        // 自动路径（启动归位、屏幕变化自愈）一律只搬窗口、不改归属 ——
        // 上一版在自愈里改 screenId，一次登录就把外接屏的布局永久改挂到了内置屏；
        // 后来改挂到 didMove 后，插外接屏时系统挪窗又会误触发 —— 故加上 isUserDraggingPartition。
        let newSid = screen.displayID
        let newKey = ScreenIdentity.stableKey(forDisplayID: newSid)
        let ownsScreen = (config.screenKey(of: id) == newKey)
        orphanedPartitions.remove(id)   // 用户亲手把它放到了这块屏上 = 它现在有家了
        config.updateQuiet { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == id }) else { return }
            parts[i]["x"] = Int(relX.rounded())
            parts[i]["y"] = Int(topY.rounded())
            if !ownsScreen {
                parts[i]["screenKey"] = newKey
                parts[i]["screenId"] = Int(newSid)
                // 用户标题栏拖到新屏 = 新的「创建家」；自动路径到不了这里
                parts[i]["createdScreenKey"] = newKey
            }
            raw["partitions"] = parts
        }
        saveSoon(0.4)

        // 拖动停止后 250ms 吸附（Alt/Option 键按住时跳过，允许自由摆放）。
        let snapEnabled = (config.settings["snapToEdges"] as? Bool) ?? true
        guard snapEnabled else { return }
        snapWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            if !NSEvent.modifierFlags.contains(.option) { self?.snapPartition(id) }
        }
        snapWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: w)
    }

    // MARK: - 保存节流

    func saveSoon(_ delay: TimeInterval) {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.config.save() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }
    func saveNow(forceSnapshot: Bool = false) {
        saveWork?.cancel()
        config.save(forceSnapshot: forceSnapshot)
    }

    // MARK: - 分区图层动态切换与激活

    /// 点击选中指定分区：抬到点击层（低于钉住、高于悬停和静止层），
    /// 其他未钉住分区降回静止层，并激活应用使之成为 key window。
    /// 钉住分区保持 `.floating`，始终在点击层之上。
    func activatePartition(_ target: PartitionPanel) {
        for p in panels {
            if p === target {
                p.activateAsNormalWindow()
                p.orderFrontRegardless()
            } else {
                p.deactivateToDesktop()
            }
        }
        // 记下「谁被临时抬起来了」：只有被记录的那一个会在失去 key 时自己降回去
        raisedPanelID = target.partitionID
        // ⚠️ **顺序是生死线，不能调回来**：`NSApp.activate` 是**异步**的（要等下一轮 runloop
        // 才真正把应用切到前台），在它**之前**调用 `makeKey()` 会被系统就地回滚 ——
        // 实测结果是：分区 `isKeyWindow` 仍然 false，key window 被顶栏面板（TopBarPanel）拿走，
        // 于是分区一条 keyDown 都收不到，⌘X / ⌘C / ⌘V 全线失效且再也不自己恢复。
        // 所以必须：先 activate → 再 makeKey → 下一拍再补一次（防 appDidBecomeActive 里被抢）。
        NSApp.activate(ignoringOtherApps: true)
        target.makeKey()
        DispatchQueue.main.async { target.makeKey() }
        // 选区只活在「正在操作的那个分区」里：其余分区收到后各自清空自己的选中
        // （判据是纯函数 `FileSelectionScope.shouldClear`，别在这里手写比较）。
        NotificationCenter.default.post(name: .portalActivePartitionChanged,
                                        object: target.partitionID)
    }

    /// 依据分区 ID 激活分区（供菜单动作如重命名/新建文件夹激活键盘焦点）
    func activatePartition(_ id: String) {
        if let p = panels.first(where: { $0.partitionID == id }) {
            activatePartition(p)
        }
    }

    /// 将所有未置顶分区降回桌面底层（.desktopLevel）
    func deactivateNonPinnedPartitions() {
        for p in panels {
            p.deactivateToDesktop()
        }
        raisedPanelID = nil
        // ⚠️ object 传 nil = 「活跃的不在任何分区里」：点到桌面 / 别的应用 / 应用退活。
        // 此时**所有**分区的选区都失效 —— 不再有「某个分区还亮着一片选中」的错觉。
        NotificationCenter.default.post(name: .portalActivePartitionChanged, object: nil)
    }

    /// 分区窗口失去 key → 临时提升到此为止。
    ///
    /// 这条是**每个窗口自己**的不变量，与「应用是否退活」「模态框是否开着」这些外部状态无关。
    /// 之所以必须补上它：原来只有「应用退活」和「点到别处」两条路会降层，
    /// 两条路都要求应用级的事件流是通的 —— 一旦哪条被卡住（历史上就是被一个
    /// 已关闭的模态框引用卡死），提升态就再也没人收，用户看到的就是「分区莫名一直置顶」。
    @objc func panelDidResignKey(_ note: Notification) {
        guard let panel = note.object as? PartitionPanel else { return }
        // ⚠️ 快速预览打开期间，分区失焦不降层，避免预览连播时界面闪烁和图层下沉
        if QuickPreview.shared.isShowing { return }
        if raisedPanelID == panel.partitionID { raisedPanelID = nil }
        panel.deactivateToDesktop()
    }

    @objc func appDidResignActive() {
        if !isModalOpen {
            deactivateNonPinnedPartitions()
        }
        // 退活正是「窗口 active 状态变化」的时点：在此补一次 tooltip 策略
        applyToolTipPolicy()
    }

    // MARK: - 鼠标命中（点击穿透）

    /// 全局 / 本地两条鼠标监视链共用的事件类型。
    static let mouseMonitorMask: NSEvent.EventTypeMask =
        [.mouseMoved, .leftMouseDown, .rightMouseDown, .leftMouseUp, .leftMouseDragged]

    /// （重新）安装全局鼠标监视器：管「光标在别的应用上移动 / 点击」时的命中裁决与降层。
    ///
    /// ⚠️ 授权状态变化后**必须重装**：未获辅助功能授权时 `addGlobalMonitorForEvents` 同样返回
    /// 非 nil 对象（只是不派发 mouseMoved），而拿到授权后这个旧对象不会自动开始工作 ——
    /// 只有重新注册才会真正收到事件。这也是 `refreshMouseMonitoring()` 存在的理由。
    func installGlobalMouseMonitor() {
        if let old = globalMouse { NSEvent.removeMonitor(old); globalMouse = nil }
        globalMouse = NSEvent.addGlobalMonitorForEvents(matching: Self.mouseMonitorMask) { [weak self] e in
            guard let self else { return }
            self.refreshHitTest()
            if e.type == .leftMouseDown || e.type == .rightMouseDown {
                // ⚠️ globalMonitor 只会接收派发给「外部其它应用」的事件，绝不会收到发给 DeskIsle 自身窗口的事件。
                // 因此只要进入这里，就表明用户点击的是外部应用（如全屏/普通窗口 Chrome、终端等）或原生桌面。
                // 绝对不能在此处调用 activatePartition 抢焦点，否则外部应用覆盖分区时，点击重叠区域会误激活底层分区！
                if !self.isModalOpen {
                    let pt = NSEvent.mouseLocation
                    let hitTopBar = self.topBars.values.contains { self.shapeContains($0, pt) }
                    let hitPreview = QuickPreview.shared.isShowing && (QuickPreview.shared.panelFrame?.contains(pt) == true)
                    if !hitTopBar && !hitPreview {
                        self.deactivateNonPinnedPartitions()
                    }
                }
            }
        }
    }

    func startMouseMonitors() {
        installGlobalMouseMonitor()
        localMouse = NSEvent.addLocalMonitorForEvents(matching: Self.mouseMonitorMask) { [weak self] e in
            self?.refreshHitTest()
            if e.type == .leftMouseDown, let w = e.window as? PartitionPanel {
                // 左键点击分区：激活应用并动态切换图层，使选中的未置顶分区升至 normal 覆盖普通应用，置顶分区依然在其上
                self?.activatePartition(w)
                // ⚠️ 顺序重要：先激活（可能改变 key 状态），再按**点击位置**决定要不要放开搜索框焦点。
                self?.releaseTextFocusIfNeeded(in: w, clickAt: e.locationInWindow)
            } else if e.type == .rightMouseDown, let w = e.window as? PartitionPanel {
                // 右键点击分区：仅提升图层以防被遮挡，绝不能在此执行 makeKey / NSApp.activate，
                // 否则会触发应用激活和 key 窗口焦点切换，打断刚刚建立的上下文菜单追踪循环（产生菜单闪现）。
                w.activateAsNormalWindow()
                w.orderFrontRegardless()
                self?.raisedPanelID = w.partitionID
            }
            return e
        }
        // ⚠️ 全局监视器装不上或未获辅助功能授权时，必须启动光标轮询兜底，否则整个应用会点不动：
        // 未被命中的分区是 `ignoresMouseEvents = true`（穿透，桌面挂件本分），
        // 唯有 `refreshHitTest()` 能将其切回可交互。
        // 在 macOS 中，即使没有辅助功能授权，`addGlobalMonitorForEvents` 也会返回非空对象（但不会派发 mouseMoved），
        // 因此不能单凭 `globalMouse == nil` 判断，必须叠加 `AXIsProcessTrusted()`。
        if globalMouse == nil || !AXIsProcessTrusted() {
            startCursorFallbackPoll()
        }
        // 窗口创建时默认不穿透。先按当前光标裁一次，避免启动后整块矩形挡住下面的浏览器，
        // 直到第一次鼠标移动才纠正。
        refreshHitTest()
    }

    /// 授权状态可能已变化（用户在系统设置里勾选 / 取消辅助功能）→ 重装全局监视器，
    /// 并据此重新决定还要不要轮询兜底。
    ///
    /// 这是**根治**路径：拿到授权后命中裁决转为纯事件驱动，轮询被 `stopCursorFallbackPoll()`
    /// 关掉，常驻唤醒归零；拿不到授权时至少回到自适应轮询（静止 1s / 活动 100ms）。
    func refreshMouseMonitoring() {
        installGlobalMouseMonitor()
        if AXIsProcessTrusted(), globalMouse != nil {
            stopCursorFallbackPoll()
        } else {
            startCursorFallbackPoll()
        }
    }

    // MARK: - 辅助功能授权状态跟踪


    /// 开始盯着辅助功能授权状态。
    ///
    /// ## 为什么只能轮询
    /// 勾选发生在**另一个进程**（系统设置），macOS 不会给本应用任何通知，
    /// 而 `AXIsProcessTrusted()` 的取值又是随勾选即时变化的 —— 只能自己定期去查。
    ///
    /// ## 为什么敢开这个轮询
    /// 命中裁决那次优化省掉的是**常驻**唤醒；这里 1s 一次的定时器的生命周期被
    /// 死死绑在「设置面板可见」这个窗口内（`presentSettingsPanel` 开、`willClose` 关），
    /// 面板一关就 invalidate，不会变成新的常驻开销。
    ///
    /// `.common` 模式是必须的：面板是 key 窗口时主 runloop 会进入其它模式，
    /// 默认模式下的定时器会在拖动面板等交互期间停摆。
    func beginAccessibilityTrustPolling() {
        endAccessibilityTrustPolling()
        lastAXTrusted = AXIsProcessTrusted()
        // 开面板时先无条件对齐一次：用户可能在面板打开之前就已经勾好了
        refreshMouseMonitoring()
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.syncAccessibilityTrust()
        }
        RunLoop.main.add(t, forMode: .common)
        axTrustTimer = t
    }

    func endAccessibilityTrustPolling() {
        axTrustTimer?.invalidate()
        axTrustTimer = nil
    }

    /// 授权状态变了才动手：重装鼠标监视链 + 通知设置面板刷新显示。
    ///
    /// ⚠️ 重装是**必须**的一步，不只是为了 UI：拿到授权后，之前那个（未授权时创建的）
    /// 全局监视器对象**不会**自动开始派发事件，不重装的话应用会一直点不动。
    func syncAccessibilityTrust() {
        let trusted = AXIsProcessTrusted()
        guard trusted != lastAXTrusted else { return }
        lastAXTrusted = trusted
        refreshMouseMonitoring()
        NotificationCenter.default.post(name: .accessibilityTrustChanged, object: nil)
        NSLog("[DeskIsle] 辅助功能授权状态变化 → trusted=%@，已重装鼠标监视链", trusted ? "YES" : "NO")
    }


    /// 快档周期（光标 / 窗口正在变化）
    static let cursorPollActive: TimeInterval = 0.1
    /// 慢档周期（一切静止，只做「确认没变」）
    static let cursorPollIdle: TimeInterval = 1.0

    func startCursorFallbackPoll() {
        guard cursorPollWork == nil else { return }
        NSLog("[DeskIsle] 未获辅助功能/输入监控授权或全局监视器不可用 → 已启用光标轮询兜底（活动 %gs / 静止 %gs）",
              Self.cursorPollActive, Self.cursorPollIdle)
        scheduleCursorPoll(Self.cursorPollActive)
    }

    /// ⚠️ 用 `DispatchWorkItem` 递归调度而不是 `DispatchSourceTimer`：
    /// 周期要按「当前是否在动」逐次变化，而 timer 的 repeating 周期是创建时定死的，
    /// 改档必须销毁重建。递归 asyncAfter 每轮自选下一档，没有这个问题。
    func scheduleCursorPoll(_ interval: TimeInterval) {
        cursorPollWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let changed = self.refreshHitTest()
            // 授权可能是运行途中才拿到的（用户去系统设置勾选）→ 自我收敛。
            //
            // ⚠️ 必须走 `refreshMouseMonitoring()`（重装）而不是只 `stopCursorFallbackPoll()`：
            // 未授权时 `addGlobalMonitorForEvents` 返回的那个对象，在拿到授权后**不会**
            // 自动开始派发事件。光关轮询而留着旧监视器，命中裁决就再也没人驱动了 ——
            // 分区始终停在 ignoresMouseEvents 上，表现是「整个应用点不动」。
            if AXIsProcessTrusted() {
                self.refreshMouseMonitoring()
                // 重装成功 ⇒ 轮询已被关掉（cursorPollWork 置 nil）⇒ 下面的 guard 会自然退出；
                // 若授权为真但监视器装不上，轮询必须继续顶着，否则同样点不动。
                guard self.cursorPollWork != nil else { return }
            }
            self.scheduleCursorPoll(changed ? Self.cursorPollActive : Self.cursorPollIdle)
        }
        cursorPollWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + interval, execute: work)
    }

    func stopCursorFallbackPoll() {
        cursorPollWork?.cancel()
        cursorPollWork = nil
        NSLog("[DeskIsle] 已检测到辅助功能授权就位 → 已关闭光标轮询兜底，转为纯事件驱动")
    }

    /// 命中裁决的**全部输入**。三者一致 ⇒ 裁决结果必然一致 ⇒ 可以早退。
    struct HitState: Equatable {
        var point: NSPoint
        var frames: [CGRect]
        var levels: [Int]
        var hiddenScreens: Set<CGDirectDisplayID>
    }


    /// 重新裁决「光标现在压在哪个窗口上」，并据此切换各窗口的穿透态。
    ///
    /// - Returns: 是否真的做了计算。`false` = 早退（输入与上次逐项相同）。
    @discardableResult
    func refreshHitTest() -> Bool {
        let pt = NSEvent.mouseLocation
        // 顶栏按 displayID 排序：字典遍历顺序不定，不排序的话几何签名会无故抖动，永远命中不了早退
        let bars = topBars.keys.sorted().compactMap { topBars[$0] }
        var frames: [CGRect] = []
        var levels: [Int] = []
        frames.reserveCapacity(bars.count + panels.count)
        levels.reserveCapacity(bars.count + panels.count)
        for tb in bars { frames.append(tb.frame); levels.append(tb.level.rawValue) }
        for p in panels { frames.append(p.frame); levels.append(p.level.rawValue) }

        let state = HitState(point: pt, frames: frames, levels: levels, hiddenScreens: config.hiddenScreens)
        if let last = lastHitState, last == state { return false }
        lastHitState = state

        let tracking = activeResizingID != nil || panels.contains { $0.retainsMouse }
        // 光标在所有窗口矩形之外（典型：正在点浏览器）：圆角形状不用算。
        // 拖窗口 / 拖边时除外，光标会离开窗口，那个窗口还得接着收鼠标。
        let hit: NSWindow?
        if !tracking && !frames.contains(where: { $0.contains(pt) }) {
            hit = nil
        } else {
            hit = hitWindow(at: pt, bars: bars)
        }

        // 只有光标真正压在可见形状上的那一个分区接收鼠标，其余穿透。
        //
        // 先前这里把「本屏未隐藏」一律设成不穿透：分区窗口是整块矩形（含圆角切掉的四角），
        // 一点选就升到普通窗口层，于是盖住 Chrome / Safari 的那一块区域连圆角外的空隙也点不进去。
        // 拖窗口 / 拖边期间光标会离开形状，这两类要继续抓着鼠标，否则拖到一半就断。
        for p in panels {
            let isHidden = config.isScreenHidden(p.screen?.displayID ?? 0)
            let tracking = p.retainsMouse || activeResizingID == p.partitionID
            let shouldIgnore = isHidden || !(hit === p || tracking)
            if p.ignoresMouseEvents != shouldIgnore {
                p.ignoresMouseEvents = shouldIgnore
            }
        }
        for tb in bars {
            let should = (hit === tb)
            if tb.ignoresMouseEvents == should { tb.ignoresMouseEvents = !should }
        }
        return true
    }

    /// 光标是否已经落在这块分区前面的另一块分区上。
    /// 更高层（钉住、点击）优先；同层则看窗口真实前后顺序。
    func isPartitionOccluded(_ id: String) -> Bool {
        guard let panel = panels.first(where: { $0.partitionID == id }) else { return false }
        let pt = NSEvent.mouseLocation
        let stack = NSApp.windows
        let selfIndex = stack.firstIndex(where: { $0 === panel }) ?? Int.max
        return panels.contains { other in
            guard other !== panel, shapeContains(other, pt) else { return false }
            if other.level.rawValue != panel.level.rawValue {
                return other.level.rawValue > panel.level.rawValue
            }
            let otherIndex = stack.firstIndex(where: { $0 === other }) ?? Int.max
            return otherIndex < selfIndex
        }
    }

    /// 从上到下找第一个可见形状包含光标的窗口。顶栏优先参与，隐藏屏上的分区不参与。
    func hitWindow(at pt: NSPoint, bars: [TopBarPanel]) -> NSWindow? {
        var ordered: [NSWindow] = bars
        let stack = NSApp.windows
        let sortedPanels = panels
            .filter { !config.isScreenHidden($0.screen?.displayID ?? 0) }
            .sorted { a, b in
                if a.level.rawValue != b.level.rawValue {
                    return a.level.rawValue > b.level.rawValue
                }
                // 同层按真实前后顺序：NSApp.windows 从前到后，下标越小越靠前。
                let ia = stack.firstIndex(where: { $0 === a }) ?? Int.max
                let ib = stack.firstIndex(where: { $0 === b }) ?? Int.max
                return ia < ib
            }
        ordered.append(contentsOf: sortedPanels)
        return ordered.first { shapeContains($0, pt) }
    }

    /// 光标是否落在窗口的**可见形状**内（圆角矩形 + 四角缩放手柄）。
    ///
    /// ⚠️ 刻意不建 `NSBezierPath`：命中裁决每秒要跑 10 次 × 窗口数，建对象 + 曲线求值
    /// 比闭式解高一个量级。圆角矩形有闭式解 —— 四个角各自只需一次「到圆心距离 ≤ 半径」。
    func shapeContains(_ w: NSWindow, _ pt: NSPoint) -> Bool {
        let r = w.frame
        guard r.contains(pt) else { return false }
        let corner: CGFloat = (w as? PartitionPanel)?.cornerRadius ?? Look.cornerRadius
        // 窗口比两个圆角还小时四角区域会重叠，闭式解的分角判定不再可靠 → 退化为矩形
        guard corner > 0, r.width > corner * 2, r.height > corner * 2 else { return true }

        let x = pt.x - r.minX
        let y = pt.y - r.minY
        let right = r.width - corner
        let top = r.height - corner
        let inCorner = { (dx: CGFloat, dy: CGFloat) -> Bool in dx * dx + dy * dy <= corner * corner }

        let inside: Bool
        if x < corner && y < corner { inside = inCorner(corner - x, corner - y) }
        else if x > right && y < corner { inside = inCorner(x - right, corner - y) }
        else if x < corner && y > top { inside = inCorner(corner - x, y - top) }
        else if x > right && y > top { inside = inCorner(x - right, y - top) }
        else { inside = true }
        if inside { return true }

        // 四角 16px 方形（8 向缩放手柄的角手柄区域）：角手柄落在圆角**切掉**的那部分，
        // 若不额外命中，光标从桌面进入角手柄时 shapeContains=false → 窗口穿透 → 手柄不触发。
        // ⚠️ 这条只能作为「圆角之外的叠加命中区」，不能并进上面的闭式解 —— 那是取反关系。
        let c: CGFloat = 16
        let gripCorners: [NSRect] = [
            NSRect(x: 0, y: 0, width: c, height: c),
            NSRect(x: r.width - c, y: 0, width: c, height: c),
            NSRect(x: 0, y: r.height - c, width: c, height: c),
            NSRect(x: r.width - c, y: r.height - c, width: c, height: c),
        ]
        return gripCorners.contains { $0.contains(NSPoint(x: x, y: y)) }
    }

}
