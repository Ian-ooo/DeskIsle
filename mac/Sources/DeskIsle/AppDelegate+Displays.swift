import AppKit
import ApplicationServices
import Carbon
import SwiftUI
import ServiceManagement
import DeskIsleCore
import DeskIsleLayout

extension AppDelegate {
    // MARK: - 多显示器

    /// 参考屏幕：第一个分区所在的屏幕，否则主屏。
    /// 单显示器环境下永远等于主屏；多显示器下分区跟随其所在屏幕。
    func referenceScreen() -> NSScreen {
        if let s = panels.first?.screen { return s }
        // 多显示器下 NSScreen.main 会随按键焦点漂移，导致分区每次启动
        // 随机落到另一个屏；优先取「光标所在屏幕」（用户正在看的屏）。
        if let s = screenUnderCursor() { return s }
        return NSScreen.main ?? NSScreen.screens.first!
    }

    /// 光标当前所在的屏幕 —— 交互发生的屏。
    /// 多显示器下「点击显示器 A 却在 B 弹出面板」的根因就是没用它：
    /// 任何用户触发的弹窗/新建/显隐都必须以这个屏为准。
    func screenUnderCursor() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) }
    }

    /// 交互目标屏：优先光标所在屏，取不到时退回参考屏。
    func activeScreen() -> NSScreen {
        screenUnderCursor() ?? referenceScreen()
    }

    /// 归属于指定显示器的分区。
    /// 优先看配置里的 `screenKey`（稳定归属）；没有稳定键时再退回窗口当前屏 /
    /// 旧 `screenId`。插拔瞬间 `panel.screen` 会漂，不能当归属真值。
    func panels(on screen: NSScreen) -> [PartitionPanel] {
        let key = ScreenIdentity.stableKey(forDisplayID: screen.displayID)
        let sid = screen.displayID
        return panels.filter { p in
            if let k = config.screenKey(of: p.partitionID) {
                return k == key
            }
            return (p.screen?.displayID ?? config.screenId(of: p.partitionID) ?? 0) == sid
        }
    }

    /// 指定显示器上的分区 ID（按配置顺序）。
    func partitionIDs(on screen: NSScreen) -> [String] {
        panels(on: screen).map { $0.partitionID }
    }

    /// 把「屏幕相对坐标（左上原点）」换算成 AppKit 全局 frame 原点。
    func nativeOrigin(_ screen: NSScreen, x: CGFloat, y: CGFloat, h: CGFloat) -> NSPoint {
        NSPoint(x: screen.frame.origin.x + x,
                y: screen.frame.origin.y + screen.frame.height - y - h)
    }

    /// 配置坐标口径下的「可视区上下边缘」。
    ///
    /// 配置 y、`nativeOrigin`、拖动回写、顶栏摆放全部以**屏幕物理顶部**为原点；
    /// 而 `visibleFrame` 把菜单栏扣掉了 —— 主屏的可视区顶部距物理顶部还有一个
    /// 菜栏高度（本机实测 60pt，副屏为 0）。凡是直接拿 `visibleFrame.height`
    /// 当纵向总高、把可视区顶当 0 的钳制，都会与落窗口径差出这个高度：
    /// 主屏上分区会被顶进菜单栏/导航栏之上（换缩放分辨率后实测必现）。
    /// 返回：`top` = 物理顶到可视区顶的距离（副屏恒 0）；`bottom` = 可视区底边（物理口径）。
    func visibleBand(on screen: NSScreen) -> (top: CGFloat, bottom: CGFloat) {
        let top = screen.frame.maxY - screen.visibleFrame.maxY
        return (top, top + screen.visibleFrame.height)
    }

    /// 分区顶部到屏幕物理顶的配置坐标距离（`y` 口径，见 `nativeOrigin`）。
    /// 显示顶栏：顶栏顶部 topInset(40) + 高 44 + 间隔 16 = 100。
    /// 隐藏顶栏：**顶部边界（可视区顶 = 菜单栏下沿）+ 同样的间隔 16** ——
    ///   主屏菜单栏 25 ⇒ 41，副屏 0 ⇒ 16。
    /// ⚠️ 隐藏态不能再写死 24：主屏菜单栏高 25，24 会让最顶部分区钻进菜单栏 1pt，
    ///   且与「和导航栏之间保留 16pt」的口径不符（11-26 修）。
    func visualTopMargin(for screen: NSScreen) -> CGFloat {
        let bottomGap: CGFloat = 16.0
        guard config.showTopBar(forScreen: screen.displayID) else {
            return visibleBand(on: screen).top + bottomGap
        }
        return TopBarPanel.topInset + TopBarPanel.height + bottomGap
    }

    // MARK: - 屏幕变化：把越界分区拉回可视区







    func startScreenObservation() {
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(screenParametersChanged),
                                               name: NSApplication.didChangeScreenParametersNotification,
                                               object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,
                                                          selector: #selector(workspaceDidWake),
                                                          name: NSWorkspace.didWakeNotification,
                                                          object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,
                                                          selector: #selector(workspaceDidWake),
                                                          name: NSWorkspace.screensDidWakeNotification,
                                                          object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,
                                                          selector: #selector(workspaceWillSleep),
                                                          name: NSWorkspace.willSleepNotification,
                                                          object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,
                                                          selector: #selector(workspaceScreensDidSleep),
                                                          name: NSWorkspace.screensDidSleepNotification,
                                                          object: nil)
        // 锁屏不一定伴随睡眠（用户手动 ⌘⌃Q /  screensaver），单独监听系统分布式通知。
        DistributedNotificationCenter.default().addObserver(self,
                                                            selector: #selector(screenDidLock),
                                                            name: NSNotification.Name("com.apple.screenIsLocked"),
                                                            object: nil)
    }

    /// 系统锁屏：所有设了密码的分区立即重新遮挡。
    @objc func screenDidLock() {
        passcodeState.lockAll()
    }

    @objc func workspaceWillSleep() {
        // 睡眠一开始就置位：覆盖「屏幕参数通知早于 didWake 到达」的时序，
        // 让唤醒过渡里的 frame 抖动一律走稳定确认，不被当成主动换档一步到位。
        wakeSettlePending = true
        passcodeState.lockAll()
        // 系统即将休眠：主动修剪内存与缓存（AppIcons 缩略图、全局搜索目录、视图缓存）
        AppIcons.pruneCache()
        GlobalSearch.invalidateCache()
        config.invalidateAllViewCaches()
    }

    @objc func workspaceScreensDidSleep() {
        wakeSettlePending = true
        passcodeState.lockAll()
        AppIcons.pruneCache()
        GlobalSearch.invalidateCache()
    }

    /// 帧稳定确认：隔 `resizeConfirmDelay` 再观察一次。
    /// 两次一致才在 heal 里确认换档并重映射；仍在变就再次推迟。
    func scheduleResizeConfirmation() {
        resizeConfirmWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.performScreenStabilizationAndHeal()
        }
        resizeConfirmWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + resizeConfirmDelay, execute: work)
    }

    @objc func workspaceDidWake() {
        // 外接显示器休眠唤醒：硬件握手（EDID Handshake）需要 1.0~1.8 秒，
        // 延迟触发自愈以避免在中间态被挤压到内置屏幕
        wakeSettlePending = true
        isDisplayGeometryTransition = true   // 立刻挡住 didMove 改归属（等 heal 结束再开）
        screenChangeDebounceWork?.cancel()
        resizeConfirmWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            // 唤醒必做一次「按配置复原」（含尺寸）：睡眠期间 macOS 可能自己改过
            // 窗口几何。唤醒帧可能还在中间态 → 走稳定确认（forceSettled=false）。
            self?.performScreenStabilizationAndHeal()
        }
        screenChangeDebounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
    }

    @objc func screenParametersChanged() {
        // 插拔 / 换分辨率：系统会先挪窗口并发 didMove，必须在 debounce 窗口内
        // 就禁止 panelDidMove 改 screenKey，否则主屏分区会被永久挂到外接屏。
        isDisplayGeometryTransition = true
        screenChangeDebounceWork?.cancel()
        resizeConfirmWork?.cancel()

        // 两条路径分开（这正是「先变化再适配」的根治点）：
        // · 唤醒周期（wakeSettlePending）：frame 会先报 EDID 中间态，必须等两帧一致才落盘，
        //   否则中间态会把尺寸永久改坏 —— 走稳定确认（0.35s debounce + 2s 再观察）。
        // · 用户主动换分辨率 / 插拔：NSScreen.frame 在通知到达时已是**最终值**，
        //   无需等待。直接换算 + 一次摆窗到位，用户只看到最终适配结果，
        //   不再经历「系统先缩放 → 2 秒后再跳到适配值」的两段变化。
        let waking = wakeSettlePending
        if waking {
            // 唤醒：EDID 中间态，0.35s debounce + 2s 稳定确认（保留）
            let work = DispatchWorkItem { [weak self] in
                self?.performScreenStabilizationAndHeal(forceSettled: false)
            }
            screenChangeDebounceWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
            return
        }

        // 主动换档：⚠️ `didChangeScreenParameters` 到达时 AppKit 往往**还没**把新
        // 分辨率写进 `NSScreen.frame`（实测晚 0.6~1.0s）。若此时直接读 frame，
        // 拿到的是旧值 → 判成「无变化」什么都不做，等下一次通知才换算 ——
        // 这正是「先停在系统适配宽高、再跳到物理宽高」的可见过渡。
        // 对策：高频轮询 NSScreen.frame，一发现它偏离基线就立刻 forceSettled 换算+摆窗，
        // 把过渡压到 AppKit 真正落帧的那一帧；最多等 500ms 兜底（超时也强制跑一次）。
        let generation = screenChangeGeneration + 1
        screenChangeGeneration = generation
        pollFrameAndHeal(generation: generation, elapsed: 0)
    }

    /// 主动换档的即时检测轮询（见 `screenParametersChanged`）。
    ///
    /// ⚠️ 实测关键：`didChangeScreenParameters` 到达时，显示硬件的新档位
    /// `CGDisplayCopyDisplayMode` / `CGDisplayBounds` **已立即更新**，但
    /// `NSScreen.frame` 要晚 ~0.5s 才刷新。若等 NSScreen.frame，用户就会看到
    /// 分区先停在系统适配宽高、0.5s 后才跳到物理宽高 —— 正是要消掉的过渡态。
    /// 所以这里用 CGDisplay 的即时尺寸检测 + 换算 + 摆窗，全程不碰滞后的 NSScreen。
    func pollFrameAndHeal(generation: Int, elapsed: TimeInterval) {
        guard generation == screenChangeGeneration, !wakeSettlePending else { return }

        // 即时档位：displayID -> (逻辑宽, 逻辑高, 全局 bounds)
        var live: [CGDirectDisplayID: (w: Double, h: Double, bounds: CGRect)] = [:]
        for s in NSScreen.screens {
            let id = s.displayID
            guard let m = CGDisplayCopyDisplayMode(id) else { continue }
            live[id] = (Double(m.width), Double(m.height), CGDisplayBounds(id))
        }
        // 与基线比：基线记的是 NSScreen.frame.size（= 逻辑宽高），口径一致
        var resized: [CGDirectDisplayID: (old: CGRect, new: CGRect)] = [:]
        for (id, v) in live {
            guard let base = stableScreenFrames[id] else { continue }
            if abs(base.width - v.w) > 0.5 || abs(base.height - v.h) > 0.5 {
                let old = CGRect(x: v.bounds.origin.x, y: v.bounds.origin.y,
                                 width: base.width, height: base.height)
                let new = CGRect(x: v.bounds.origin.x, y: v.bounds.origin.y,
                                 width: v.w, height: v.h)
                resized[id] = (old, new)
            }
        }
        if !resized.isEmpty {
            applyImmediateResolutionChange(resized: resized, live: live)
            return
        }
        if elapsed >= 0.5 {
            // 兜底：CGDisplay 也没测到变化（可能只是系统挪窗/插拔），走原 heal 复原
            let work = DispatchWorkItem { [weak self] in
                self?.performScreenStabilizationAndHeal(forceSettled: true)
            }
            screenChangeDebounceWork = work
            DispatchQueue.main.async(execute: work)
            return
        }
        let work = DispatchWorkItem { [weak self] in
            self?.pollFrameAndHeal(generation: generation, elapsed: elapsed + 0.016)
        }
        screenChangeDebounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.016, execute: work)
    }

    /// 主动换档即时落地：用 CGDisplay 的新旧逻辑尺寸换算配置，并按新 bounds 摆窗。
    /// 全程用 CGDisplayBounds（即时），不等滞后的 NSScreen.frame。
    func applyImmediateResolutionChange(
        resized: [CGDirectDisplayID: (old: CGRect, new: CGRect)],
        live: [CGDirectDisplayID: (w: Double, h: Double, bounds: CGRect)]
    ) {
        ScreenIdentity.invalidateCache()
        // 1) 换算配置（纯数据，用 CGDisplay 尺寸；与 renormalizeSizesAfterResize 同源）
        if renormalizeSizesAfterResize(resized: resized) { saveSoon(0.15) }
        // 2) 立即把基线推进到新档位，避免后续 heal 重复换算
        for (id, v) in live {
            stableScreenFrames[id] = CGRect(x: v.bounds.origin.x, y: v.bounds.origin.y,
                                            width: v.w, height: v.h)
            lastObservedFrames[id] = stableScreenFrames[id]!
        }
        // 记录逻辑尺寸基线（用 CGDisplay 即时值，不走 syncLogicalSizeBaselines 的 NSScreen 读取）。
        // ⚠️ 必须用 config.setLogicalSize（键=stableKey、值=Int），否则与主 heal 的键/值口径
        // 不一致，后续 NSScreen.frame 落地触发的 heal 会读到「未更新」的基线，二次换算。
        for (id, v) in live {
            config.setLogicalSize(width: v.w, height: v.h, forScreen: id)
        }
        saveSoon(0.15)

        // 3) 立即摆窗：按配置几何 + CGDisplay 新 bounds 算原生 frame。
        //    这里只改尺寸与必要的平移；位置口径沿用 nativeOrigin（改用 CGDisplayBounds）。
        isProgrammaticMove = true
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        for panel in panels {
            let pid = panel.partitionID
            guard let key = config.screenKey(of: pid),
                  let did = displayIDForStableKeyImmediate(key, live: live) else { continue }
            guard let v = live[did] else { continue }
            let w = CGFloat(config.num("width", of: pid))
            let collapsed = config.bool("isCollapsed", of: pid)
            let h: CGFloat = collapsed ? PartitionMetrics.headerHeight
                                       : CGFloat(config.num("height", of: pid))
            let x = CGFloat(config.num("x", of: pid)) + v.bounds.origin.x
            let yNative = v.bounds.origin.y + v.bounds.height
                          - CGFloat(config.num("y", of: pid)) - h
            let f = NSRect(x: x, y: yNative, width: w, height: h)
            if !framesNearlyEqual(panel.frame, f) { panel.applyFramePreservingIntent(f) }
        }
        NSAnimationContext.endGrouping()
        isProgrammaticMove = false
        // 顶栏同样按新档位重建（每屏一个），与分区同帧更新，避免顶栏晚 0.5s 跳变。
        rebuildTopBars()
        for (_, tb) in topBars { tb.orderFrontRegardless() }
        refreshHitTest()
        isDisplayGeometryTransition = false
    }

    /// 稳定键 → 运行时 displayID，直接用 CGDisplay 在线列表算，不依赖可能滞后的
    /// `ScreenIdentity.screen(forKey:)`（后者遍历 NSScreen.screens）。
    func displayIDForStableKeyImmediate(
        _ key: String,
        live: [CGDirectDisplayID: (w: Double, h: Double, bounds: CGRect)]
    ) -> CGDirectDisplayID? {
        for id in live.keys where ScreenIdentity.stableKey(forDisplayID: id) == key { return id }
        return nil
    }

    /// 同屏换缩放档位后的物理尺寸换算：按逻辑分辨率比（及可选物理毫米）
    /// 缩放已保存的 x/y/width/height 并写回配置，使玻璃上的物理毫米尽量不变。
    ///
    /// 只处理 `resized` 里出现的 displayID（= 同一运行时 ID 上 frame 已稳定变化），
    /// 即同一块物理屏的逻辑分辨率变化；新插的屏没有 old frame，不会进这里。
    /// 插拔导致的归属迁移不在此处理。
    ///
    /// 拿不到物理毫米时退回「仅用逻辑宽/高比」（见 `PhysicalGeometryScale`）。
    func renormalizeSizesAfterResize(resized: [CGDirectDisplayID: (old: CGRect, new: CGRect)]) -> Bool {
        guard !resized.isEmpty else { return false }
        var changed = false
        config.updateQuiet { raw in
            guard var parts = raw["partitions"] as? [[String: Any]] else { return }
            for i in 0..<parts.count {
                guard let key = parts[i]["screenKey"] as? String, !key.isEmpty,
                      let scr = ScreenIdentity.screen(forKey: key),
                      let pair = resized[scr.displayID] else { continue }

                let oldW = Double(pair.old.width)
                let oldH = Double(pair.old.height)
                let newW = Double(pair.new.width)
                let newH = Double(pair.new.height)

                // 当前物理毫米（同屏换档时新旧应接近；旧 mm 拿不到就只用逻辑比）
                let mm = CGDisplayScreenSize(scr.displayID)
                let newMMW: Double? = mm.width > 1 ? Double(mm.width) : nil
                let newMMH: Double? = mm.height > 1 ? Double(mm.height) : nil

                let frame = PhysicalGeometryScale.Frame(
                    x: Config.num(parts[i]["x"]),
                    y: Config.num(parts[i]["y"]),
                    width: Config.num(parts[i]["width"]),
                    height: Config.num(parts[i]["height"])
                )
                guard let scaled = PhysicalGeometryScale.scaleFrame(
                    frame,
                    oldLogicalWidth: oldW, oldLogicalHeight: oldH,
                    newLogicalWidth: newW, newLogicalHeight: newH,
                    oldPhysicalWidthMM: newMMW, oldPhysicalHeightMM: newMMH,
                    newPhysicalWidthMM: newMMW, newPhysicalHeightMM: newMMH
                ) else { continue }

                parts[i]["x"] = Int(scaled.x)
                parts[i]["y"] = Int(scaled.y)
                parts[i]["width"] = Int(scaled.width)
                parts[i]["height"] = Int(scaled.height)
                changed = true
                NSLog("[DeskIsle] physicalScale screen=%@ %.0fx%.0f→%.0fx%.0f id=%@ %.0fx%.0f@%.0f,%.0f → %.0fx%.0f@%.0f,%.0f",
                      key as NSString,
                      oldW, oldH, newW, newH,
                      (parts[i]["id"] as? String ?? "?") as NSString,
                      frame.width, frame.height, frame.x, frame.y,
                      scaled.width, scaled.height, scaled.x, scaled.y)
            }
            if changed { raw["partitions"] = parts }
        }
        return changed
    }

    /// 冷启动：只把窗口夹进当前可用区，**不改配置里的 height/x/y**。
    /// 配置高度若因过渡态 `visibleFrame` 被写矮就回不来；窗口临时矮一点，
    /// 等 `scheduleLaunchGeometrySettle` 确认稳定后再按已保存坐标复原（仍不落盘）。
    func applyTemporaryLaunchClamps() {
        isProgrammaticMove = true
        for panel in panels {
            let id = panel.partitionID
            if orphanedPartitions.contains(id) { continue }
            guard let home = homeScreen(forPartition: id) else { continue }
            let desired = placePreservingSize(storedFrame(of: id, on: home), on: home)
            panel.applyFramePreservingIntent(desired)
        }
        isProgrammaticMove = false
    }

    /// 分区归属屏（稳定键优先）。找不到在线屏时返回 nil（寄放中）。
    func homeScreen(forPartition id: String) -> NSScreen? {
        if let key = config.screenKey(of: id) {
            return ScreenIdentity.screen(forKey: key)
        }
        if let sid = config.screenId(of: id) { return screen(id: sid) }
        return panels.first(where: { $0.partitionID == id })?.screen
    }

    /// 新屏刚出现时，若多名分区的 `screenKey` 一起落到新屏且与 `createdScreenKey` 不符，
    /// 回滚到创建屏（并同步 screenId）。返回是否改过配置。
    @discardableResult
    func revertMassOwnershipIfNeeded(onto newlyAppearedKeys: Set<String>) -> Bool {
        guard !newlyAppearedKeys.isEmpty else { return false }
        var screenKeys: [String] = []
        var createdKeys: [String] = []
        var ids: [String] = []
        for p in config.partitions {
            guard let id = p["id"] as? String else { continue }
            ids.append(id)
            screenKeys.append((p["screenKey"] as? String) ?? "")
            createdKeys.append((p["createdScreenKey"] as? String) ?? "")
        }
        let idxs = ScreenKeyMigration.indicesForMassReassignRevert(
            screenKeys: screenKeys, createdKeys: createdKeys, newlyAppearedKeys: newlyAppearedKeys)
        guard !idxs.isEmpty else { return false }
        config.updateQuiet { raw in
            guard var parts = raw["partitions"] as? [[String: Any]] else { return }
            // 只把误挂的 screenKey / screenId 恢复到 createdScreenKey。
            // x/y/width/height 一律保留已保存的本地坐标，不得经另一块屏的
            // frame.origin 换算（外接屏 origin.y = -30 把相对 y 写成 130，正是这类换算）。
            for i in idxs {
                let id = ids[i]
                guard let pi = parts.firstIndex(where: { ($0["id"] as? String) == id }) else { continue }
                let created = createdKeys[i]
                parts[pi]["screenKey"] = created
                if let sid = ScreenIdentity.displayID(forKey: created) {
                    parts[pi]["screenId"] = Int(sid)
                }
            }
            raw["partitions"] = parts
        }
        NSLog("[DeskIsle] 批量误挂到新屏，已按 createdScreenKey 回滚 %d 个分区（保留原保存坐标）", idxs.count)
        return true
    }

    /// 冷启动帧稳定确认：与唤醒路径同量级延迟，连续两次屏幕 frame 一致后
    /// 再按已保存坐标摆窗（仍不把夹取写入配置）；仍在变则再等一轮。
    func scheduleLaunchGeometrySettle() {
        launchGeometryPending = true
        launchGeometrySettleWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.performLaunchGeometrySettle()
        }
        launchGeometrySettleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + resizeConfirmDelay, execute: work)
    }

    func performLaunchGeometrySettle() {
        guard launchGeometryPending else { return }
        ScreenIdentity.invalidateCache()
        let current = Dictionary(uniqueKeysWithValues: NSScreen.screens.map { ($0.displayID, $0.frame) })
        guard !current.isEmpty else {
            scheduleLaunchGeometrySettle()
            return
        }
        // 与 ScreenFrameSettler 同口径：基线空则先登记；仍在变则推迟；稳定后按配置摆窗。
        if stableScreenFrames.isEmpty {
            stableScreenFrames = current
            lastObservedFrames = current
            scheduleLaunchGeometrySettle()
            return
        }
        let decision = ScreenFrameSettler.decide(stable: stableScreenFrames,
                                                 lastObserved: lastObservedFrames,
                                                 current: current)
        lastObservedFrames = current
        if decision.transitioning {
            scheduleLaunchGeometrySettle()
            return
        }
        stableScreenFrames = current
        launchGeometryPending = false
        // 关机前后缩放档位可能变了：按上次落盘的逻辑尺寸做物理换算并写回，再摆窗。
        renormalizeStaleWidthsAtLaunch()
        // 稳定后按（可能刚换算过的）已保存坐标摆窗。
        isProgrammaticMove = true
        for panel in panels {
            let id = panel.partitionID
            guard let home = homeScreen(forPartition: id) else { continue }
            orphanedPartitions.remove(id)
            // 保尺寸：过渡态 visibleFrame 偏矮时不得压矮已保存高度
            reassertStoredFrame(panel, on: home)
        }
        isProgrammaticMove = false
        refreshHitTest()
    }

    /// 冷启动：对照配置里记录的每屏逻辑尺寸，若当前逻辑分辨率变了则按物理比例换算点尺寸。
    /// 没有记录（升级后首次）只登记基线并落盘，不猜、不改分区几何。
    func renormalizeStaleWidthsAtLaunch() {
        syncLogicalSizeBaselines(allowPartitionScale: true)
    }

    /// 屏幕列表稳定后：把各在线屏当前逻辑尺寸写入 `logicalSizeByScreen` 并持久化。
    ///
    /// - 无旧基线：只补基线落盘，不改分区 x/y/w/h。
    /// - 基线未变：不重复写盘，不改分区几何。
    /// - 基线已变且 `allowPartitionScale`：先按旧基线换算分区，再更新基线。
    @discardableResult
    func syncLogicalSizeBaselines(allowPartitionScale: Bool) -> Bool {
        var resized: [CGDirectDisplayID: (old: CGRect, new: CGRect)] = [:]
        var recordIDs: [CGDirectDisplayID] = []
        for s in NSScreen.screens {
            let newF = s.frame
            let stored = config.logicalSize(forScreen: s.displayID)
            let decision = PhysicalGeometryScale.baselineDecision(
                storedWidth: stored?.width,
                storedHeight: stored?.height,
                currentWidth: Double(newF.width),
                currentHeight: Double(newF.height))
            if allowPartitionScale, decision.scalePartitions, let stored {
                let oldRect = CGRect(x: newF.origin.x, y: newF.origin.y,
                                     width: stored.width, height: stored.height)
                resized[s.displayID] = (oldRect, newF)
            }
            if decision.recordBaseline {
                recordIDs.append(s.displayID)
            }
        }
        var persist = false
        if allowPartitionScale, renormalizeSizesAfterResize(resized: resized) {
            persist = true
        }
        for s in NSScreen.screens where recordIDs.contains(s.displayID) {
            config.setLogicalSize(width: Double(s.frame.width),
                                  height: Double(s.frame.height),
                                  forScreen: s.displayID)
            persist = true
        }
        if persist {
            saveSoon(0.2)
        }
        return persist
    }

    /// 唤醒与插拔走同一条路径：`placeAllPartitionsOnce` 会按配置逐一比对并复原
    /// （尺寸、位置）。睡眠期间 macOS 可能自行改过窗口几何，配置由拖动实时回写、
    /// 始终是最新的，按它复原无损。
    /// - Parameter forceSettled: true = 调用方已确认当前 frame 是最终值（用户主动换分辨率/
    ///   插拔），跳过「连续两帧一致」判定，直接用 stable→current 作为确认对，一次换算摆窗到位。
    ///   false = 唤醒路径，frame 可能是 EDID 中间态，必须等两帧一致才落盘。
    func performScreenStabilizationAndHeal(forceSettled: Bool = false) {

        // 屏幕集合刚变过 —— 运行时 ID 会被**复用**给另一块屏，稳定键缓存必须先作废，
        // 否则会把新屏当成旧屏（症状：分区被搬到自己以为的「家」，其实是别人的屏）。
        ScreenIdentity.invalidateCache()
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }
        let alive = Set(screens.map { $0.displayID })

        // 1) 补齐屏归属（稳定键）。**只补不改**：拿不准就留到下一次（见 `migrateScreenKeys`）。
        if config.ensureScreenKeys() { saveSoon(0.2) }
        // 1.1) 补齐创建屏记录（缺字段时从当前 screenKey 种子；不覆盖已有值）。
        if config.ensureCreatedScreenKeys() { saveSoon(0.2) }

        // 1.5) 识别「同 ID 换分辨率」。
        // 两条路径（根因见 `screenParametersChanged`）：
        // · forceSettled=true（主动换分辨率/插拔）：当前 frame 就是最终值，直接用
        //   stable→current 生成确认对，立即换算 + 摆窗，用户只看到最终适配结果。
        // · forceSettled=false（唤醒）：macOS 会先报 EDID 中间态 frame，必须连续两帧
        //   一致才认账；否则中间态被当最终值落盘，尺寸永久改坏（高度只缩不放）。
        // 记录**新旧两份 frame**：物理换算（见 1.6）需要旧屏尺寸算比例。
        var currentFrames: [CGDirectDisplayID: CGRect] = [:]
        for s in screens {
            currentFrames[s.displayID] = s.frame
        }
        // 显示器集合变化（插拔）：基线与观察里已消失的屏一并剔除，防陈旧条目。
        for k in stableScreenFrames.keys where currentFrames[k] == nil {
            stableScreenFrames.removeValue(forKey: k)
        }
        for k in lastObservedFrames.keys where currentFrames[k] == nil {
            lastObservedFrames.removeValue(forKey: k)
        }
        if stableScreenFrames.isEmpty { stableScreenFrames = currentFrames }  // 首次：登记基线
        let decision = ScreenFrameSettler.decide(stable: stableScreenFrames,
                                                 lastObserved: lastObservedFrames,
                                                 current: currentFrames)
        // 主动换档：把「与基线不同」的屏直接当已确认（old=基线, new=当前），不等第二帧；
        // 唤醒：沿用 settler 的严格确认（连续两帧一致且 ≠ 基线）。
        var confirmed = decision.confirmed
        if forceSettled {
            confirmed = [:]
            for k in decision.changedKeys {
                if let old = stableScreenFrames[k], let new = currentFrames[k] {
                    confirmed[k] = (old, new)
                }
            }
        }
        let transitionSettled = forceSettled || !decision.transitioning
        let frameChangedScreens = decision.changedKeys
        // 本轮新出现的屏（插外接）：用「当前有、稳定基线没有」的 displayID → 稳定键。
        // 若大批分区的 screenKey 突然落在这些新键上且与 createdScreenKey 不符，视为误挂并回滚。
        let previousIDs = Set(stableScreenFrames.keys)
        let newlyAppearedKeys: Set<String> = Set(
            currentFrames.keys
                .filter { !previousIDs.contains($0) }
                .map { ScreenIdentity.stableKey(forDisplayID: $0) }
        )
        if revertMassOwnershipIfNeeded(onto: newlyAppearedKeys) { saveSoon(0.2) }
        lastObservedFrames = currentFrames
        if !frameChangedScreens.isEmpty {
            if transitionSettled {
                stableScreenFrames = currentFrames   // 确认完成（或新屏上线），基线采纳当前几何
            } else {
                // 还在过渡：安排下一次观察；确认之前反复推迟，直到连续两次一致。
                scheduleResizeConfirmation()
            }
        }

        // 1.6) 同屏逻辑分辨率已稳定变化：按物理毫米尽量不变，换算点尺寸并写回配置。
        // 只处理 settler 确认的同 displayID 换档（不是插到另一块屏）。
        // 换算后第 2 步 reassert 会读到新配置；placePreservingSize / constrainFrameRect
        // 仍拒绝「非本意」的系统缩窗，但 applyFramePreservingIntent 允许这次有意改 w/h。
        if transitionSettled, !confirmed.isEmpty {
            if renormalizeSizesAfterResize(resized: confirmed) {
                saveSoon(0.15)
            }
        }
        // 屏幕列表稳定后登记逻辑尺寸基线并落盘（即使没有换算分区）。
        // 若上面 1.6 已按 confirmed 的旧 frame 换算过，这里只把基线更新为当前逻辑尺寸。
        // heal 会取消冷启动 settle，所以基线落盘必须在这里也能完成。
        if transitionSettled {
            syncLogicalSizeBaselines(allowPartitionScale: confirmed.isEmpty)
        }

        // 显示器被拔掉后清理内存态的「已隐藏」标记（按运行时 ID 存，ID 会被复用）
        config.pruneHiddenScreens(keeping: alive)
        // ⚠️ 这里**不再清理**按屏设置与布局预设。
        // 它们现在按稳定键存，「那块屏暂时不在线」不等于「用户不要那份设置」——
        // 拔掉外接屏再插回来应当原样恢复（对齐模式 / 锁定 / 顶栏显隐 / 布局预设）。
        // 上一版按运行时数字 ID 存，不清就会「继承」给拿到同一 ID 的另一块屏；
        // 那是数字 ID 的问题，不是这些设置的问题 —— 换掉标识之后这笔清理就该退休了。

        // 2) 归位：过渡中不强制 setFrame（中间态几何 + 旧点尺寸再跳新尺寸是闪烁主因）。
        // 帧稳定后：1.6 已写好转后配置 → 这里一次性按最终几何落地；已对齐则跳过 setFrame。
        // 不再紧接着再跑一遍 ensurePartitionsInBounds（同一次 heal 双 setFrame 会闪）。
        //
        // ⚠️ 判据不能只看 `transitionSettled`：唤醒时可能 current==stable 但
        // current!=lastObserved（上次观察停在中间态），此时 changedKeys 为空、
        // transitioning=true，若只等 settled 就既不摆窗、也不安排下一次确认 ——
        // 窗口会被永久留在睡眠期间被系统改过的几何上。几何与基线一致时摆窗是安全的
        // （placeAllPartitionsOnce 只按配置复原、不改配置），故单独放行这一支。
        if transitionSettled || frameChangedScreens.isEmpty {
            placeAllPartitionsOnce(reason: "heal-settled")
            // AppKit 仍可能在 heal 返回后迟到压缩；仅当检测到偏离时补救（见 schedulePostHealReasserts）。
            schedulePostHealReasserts()
        }
        // 顶栏与屏幕集合一一对应：按当前屏幕重建（新增屏补顶栏、拔掉的屏移除顶栏）
        rebuildTopBars()
        for (_, tb) in topBars { tb.orderFrontRegardless() }
        refreshHitTest()
        // heal 已在稳定几何下登记过逻辑尺寸基线：冷启动那条延后 settle 不必再跑。
        // 仍在过渡时不要取消 launch settle，否则基线可能一直不落盘。
        if launchGeometryPending, transitionSettled {
            launchGeometryPending = false
            launchGeometrySettleWork?.cancel()
            launchGeometrySettleWork = nil
        }
        isDisplayGeometryTransition = false
        // 唤醒过渡可能延续到第二次确认；只在真正稳定后才解除标记，
        // 否则中途再来的屏幕通知会被误判成「主动换档」一步到位、把中间态落盘。
        if transitionSettled { wakeSettlePending = false }
    }

    /// 一次布局里把所有分区按（可能刚换算过的）配置几何落地；批内 duration=0，已对齐则跳过。
    @discardableResult
    func placeAllPartitionsOnce(reason: String) -> Int {
        isProgrammaticMove = true
        var n = 0
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        for panel in panels {
            let pid = panel.partitionID
            guard let key = config.screenKey(of: pid) else { continue }
            if let home = ScreenIdentity.screen(forKey: key) {
                orphanedPartitions.remove(pid)
                if reassertStoredFrame(panel, on: home) { n += 1 }
            } else {
                orphanedPartitions.insert(pid)
                let cur = panel.screen ?? self.referenceScreen()
                let w = CGFloat(config.num("width", of: pid))
                let collapsed = config.bool("isCollapsed", of: pid)
                let displayH: CGFloat = collapsed
                    ? PartitionMetrics.headerHeight
                    : CGFloat(config.num("height", of: pid))
                var f = panel.frame
                f.size = NSSize(width: w, height: displayH)
                let placed = placePreservingSize(f, on: cur)
                if !framesNearlyEqual(panel.frame, placed) {
                    panel.applyFramePreservingIntent(placed)
                    n += 1
                }
            }
        }
        NSAnimationContext.endGrouping()
        isProgrammaticMove = false
        if n > 0 {
            NSLog("[DeskIsle] placeAllPartitionsOnce(%@): updated %d panel(s)", reason as NSString, n)
        }
        return n
    }

    /// 按已保存几何摆窗：宽高取自配置，越界只平移，**本函数不改尺寸、不写配置**。
    ///
    /// 系统事件（启动 settle / 插拔 / 唤醒 / heal）默认按已保存的归属屏 + 本地坐标摆窗。
    /// 例外：同屏逻辑分辨率变化时，`renormalizeSizesAfterResize` 会先按物理比例换算并写回配置，
    /// 再由本路径 / reassert 应用换算后的几何。用户新建、标题栏拖动、缩放分区仍会直接写盘。
    func ensurePartitionsInBounds() {
        _ = placeAllPartitionsOnce(reason: "ensureInBounds")
    }

    /// 新建分区时找一个不与现有分区重叠的空位（Electron 的自动避让）。
    /// 按**目标屏当前的对齐模式**找无重叠空位：top 行优先（左上→右下）、
    /// left 列优先（排满一列再换列）、right 从右往左列优先。兜底级联偏移。
    func findFreeSlot(width w: CGFloat, height h: CGFloat,
                      on target: NSScreen? = nil) -> (x: CGFloat, y: CGFloat) {
        let screen = target ?? referenceScreen()
        let mode = config.alignMode(forScreen: screen.displayID)
        let margin = Layout.margin, gap = Layout.gap
        let top: CGFloat = visualTopMargin(for: screen)
        let maxX = screen.frame.width - margin
        let maxY = screen.frame.height - 40
        // 只统计**本屏**分区占位：其他屏的坐标是相对它们自己屏幕的，混进来会误判重叠
        let localIDs = Set(partitionIDs(on: screen))
        let rects: [NSRect] = config.partitions.compactMap {
            guard let id = $0["id"] as? String, localIDs.contains(id) else { return nil }
            return NSRect(x: Config.num($0["x"]), y: Config.num($0["y"]),
                          width: Config.num($0["width"]), height: Config.num($0["height"]))
        }
        let occupied: (NSRect) -> Bool = { cand in rects.contains { $0.intersects(cand) } }

        switch mode {
        case "left":
            var colX = margin
            while colX + w <= maxX {
                var y = top
                while y + h <= maxY {
                    if !occupied(NSRect(x: colX, y: y, width: w, height: h)) { return (colX, y) }
                    y += gap
                }
                colX += gap
            }
        case "right":
            var colX = maxX - w
            while colX >= margin {
                var y = top
                while y + h <= maxY {
                    if !occupied(NSRect(x: colX, y: y, width: w, height: h)) { return (colX, y) }
                    y += gap
                }
                colX -= gap
            }
        default:
            var y = top
            while y + h <= maxY {
                var x = margin
                while x + w <= maxX {
                    if !occupied(NSRect(x: x, y: y, width: w, height: h)) { return (x, y) }
                    x += gap
                }
                y += gap
            }
        }
        // 兜底：级联偏移
        let n = config.partitions.count
        return (x: margin + CGFloat(n % 8) * 40, y: top + CGFloat(n % 8) * 30)
    }

    func updateNote(_ id: String, _ text: String) {
        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == id }) else { return }
            parts[i]["noteContent"] = text
            raw["partitions"] = parts
        }
        saveSoon(0.5)
    }

    func toggleTodo(_ pid: String, _ tid: String) {
        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == pid }),
                  var todos = parts[i]["todos"] as? [[String: Any]] else { return }
            for j in 0..<todos.count where (todos[j]["id"] as? String) == tid {
                todos[j]["completed"] = !(todos[j]["completed"] as? Bool ?? false)
            }
            parts[i]["todos"] = todos
            raw["partitions"] = parts
        }
        saveSoon(0.2)
    }

}
