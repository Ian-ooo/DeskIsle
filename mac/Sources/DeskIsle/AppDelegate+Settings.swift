import AppKit
import ApplicationServices
import Carbon
import SwiftUI
import ServiceManagement
import DeskIsleCore
import DeskIsleLayout

extension AppDelegate {
    // MARK: - 设置模态框


    /// **真的**有一个模态框开着吗？
    ///
    /// ⚠️ 判据必须是 `isVisible` 而不是「引用非空」—— 面板的 styleMask 带 `.closable`，
    /// 用户点左上角红叉（或按 ⌘W）关闭时**不会**走 SwiftUI 里的 `onClose` 回调，
    /// `settingsPanel` 会一直指向一个已经关闭的窗口。而「有模态开着就不降层」这道门禁
    /// 一旦卡死，未置顶分区被点过之后就再也回不到桌面层 —— 表现正是
    /// 「没设置置顶的分区一直浮在最前面，只能手动点一下置顶再点一下才降回来」。
    var isModalOpen: Bool { settingsPanel?.isVisible == true }

    /// 所有设置类模态框的唯一出口：尺寸、层级、落位、替换旧面板的逻辑只此一份。
    /// `target` 决定面板落在哪块屏幕 —— 必须显式传入，不能依赖 `NSScreen.main`（随焦点漂移）。
    func presentSettingsPanel<V: View>(_ view: V, on target: NSScreen) {
        let host = NSHostingController(rootView: view)
        // 不让 SwiftUI 按内容理想高度改窗口。否则系统设置内容一长，
        // 窗口被撑高，「完成」就跟着滚到屏幕外面。
        host.sizingOptions = []
        let w = ModalPanelSize.width, h = ModalPanelSize.height
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: w, height: h),
                        styleMask: [.titled, .closable, .fullSizeContentView],
                        backing: .buffered, defer: false)
        p.titlebarAppearsTransparent = true
        p.titleVisibility = .hidden
        p.contentViewController = host
        p.setContentSize(NSSize(width: w, height: h))
        p.isReleasedWhenClosed = false
        p.level = .modalPanel
        // 任何弹窗都要能跨 Space 出现，否则会「窗口存在但不可见」（落在别的屏的非当前 Space）
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // 设置面板只出现在主屏。center() 会跟着焦点屏走，这里按主屏可视区自己摆。
        let home = primaryScreen()
        _ = target
        let vf = home.visibleFrame
        p.setFrameOrigin(NSPoint(x: vf.midX - w / 2, y: vf.midY - h / 2))
        settingsPanel?.close()
        settingsPanel = p
        // 面板可能被红叉 / ⌘W 直接关掉 —— 那条路不走 SwiftUI 的 onClose，
        // 必须用窗口自己的 willClose 兜住，否则 `settingsPanel` 会变成一个
        // 「指向已关闭窗口」的僵尸引用，把所有降层门禁永久卡死（见 isModalOpen）。
        if let old = settingsCloseToken { NotificationCenter.default.removeObserver(old) }
        settingsCloseToken = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: p, queue: .main
        ) { [weak self, weak p] _ in
            guard let self, let p else { return }
            if self.settingsPanel === p { self.settingsPanel = nil }
            if let t = self.settingsCloseToken {
                NotificationCenter.default.removeObserver(t)
                self.settingsCloseToken = nil
            }
            // 面板关了就别再查授权了 —— 这条轮询的存在时间只到面板可见为止
            self.endAccessibilityTrustPolling()
            self.deactivateNonPinnedPartitions()
        }
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
        // 面板可见期间跟踪授权状态：用户在系统设置里勾上之后回到这里，状态应当立刻翻过来
        beginAccessibilityTrustPolling()
    }

    func openGlobalSettings() {
        // 与「新建分区」「分区设置」共用同一个面板工厂：尺寸、层级、落位逻辑只有一份
        presentSettingsPanel(
            GlobalSettingsView(config: config, onClose: { [weak self] in self?.closeSettings() }),
            on: activeScreen())
    }

    /// 新建分区模态框。
    func openNewPartitionModal(onScreenID sid: CGDirectDisplayID? = nil) {
        // 面板落在「触发它的那块屏幕」（顶栏所在屏）→ 新建的分区也归到该屏
        let target = resolvedScreen(sid)
        presentSettingsPanel(NewPartitionView(
            onSelectFolder: { [weak self] in self?.selectFolder() },
            onCreate: { [weak self] type, folderPath, title, exts in
                self?.closeSettings()
                self?.createPartition(type: type, folderPath: folderPath, title: title,
                                      extensions: exts, onScreenID: target.displayID)
            },
            onClose: { [weak self] in self?.closeSettings() }
        ), on: target)
    }

    /// 分区级设置模态框（补 Electron「分区个性化设置」的能力）。
    func openPartitionSettings(_ id: String) {
        guard config.partition(id) != nil else { return }
        // 面板里能改名称/映射目录/后缀规则/尺寸，锁定时整体拦住（而不是「让你改完再拒绝保存」）
        if blockedByLock(id, action: "打开分区设置") { return }
        let target = panels.first(where: { $0.partitionID == id })?.screen ?? activeScreen()
        presentSettingsPanel(PartitionSettingsView(
            id: id,
            config: config,
            onSelectFolder: { [weak self] in self?.selectFolder() },
            onSave: { [weak self] title, folderPath, exts, viewMode, width, height, style in
                self?.closeSettings()
                self?.applyPartitionSettings(id: id, title: title, folderPath: folderPath,
                                             extensions: exts, viewMode: viewMode,
                                             width: width, height: height,
                                             style: style)
            },
            onDelete: { [weak self] in
                self?.closeSettings()
                self?.confirmRemovePartition(id)
            },
            onClose: { [weak self] in self?.closeSettings() },
            onSetPasscode: { [weak self] pin in self?.setPasscode(id, pin: pin) ?? false },
            onVerifyRemovePasscode: { [weak self] pin in
                self?.verifyAndRemovePasscode(id, pin: pin) ?? .noPassword
            },
            onVerifyPasscode: { [weak self] pin in
                self?.verifyPasscode(id, pin: pin) ?? .noPassword
            }
        ), on: target)
    }

    /// 应用分区级设置。只回写对该类型有意义的字段 ——
    /// 例如给 todo 分区塞 `folderPath` 会污染配置（并被导出到其他端）。
    func applyPartitionSettings(id: String, title: String, folderPath: String?,
                               extensions: [String]?, viewMode: String,
                               width: Int? = nil, height: Int? = nil,
                               style: [String: Any]? = nil) {
        // 面板打开**期间**才被锁上的情况：入口拦不到，这里再拦一次（此时面板已关，答案是「没保存」）
        if blockedByLock(id, action: "修改分区设置") { return }
        guard let type = config.str("type", of: id) else { return }
        let icon = PartitionSettingsView.typeMeta[type]?.emoji ?? ""
        let label = PartitionSettingsView.typeMeta[type]?.label ?? type
        let body = title.isEmpty ? label : title
        let newTitle = icon + String(body.prefix(10))

        let oldFolder = config.str("folderPath", of: id) ?? ""
        var resolvedFolder = folderPath
        if type == "invoice", let p = folderPath, !p.isEmpty,
           InvoiceStore.standardizedPath(p) != InvoiceStore.standardizedPath(oldFolder) {
            do {
                resolvedFolder = try relocateInvoiceFolder(id, from: oldFolder, to: p)
            } catch {
                Toast.shared.show("无法更换归档位置", detail: error.localizedDescription, icon: "exclamationmark.triangle.fill")
                return
            }
        }
        let folderChanged = (resolvedFolder != nil) && (resolvedFolder != oldFolder)

        // 尺寸：面板总是把当前值一起带回来，只有真变了才动窗口 ——
        // 否则每次改个标题都会 setSize 一次（视觉上会闪一下，也会多写一次配置）。
        let oldWidth = Int(config.num("width", of: id).rounded())
        let oldHeight = Int(config.num("height", of: id).rounded())
        let newWidth = width.flatMap { $0 > 0 ? $0 : nil }
        let newHeight = height.flatMap { $0 > 0 ? $0 : nil }
        let widthChanged = newWidth != nil && newWidth != oldWidth
        let heightChanged = newHeight != nil && newHeight != oldHeight

        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == id }) else { return }
            parts[i]["title"] = newTitle
            if let w = newWidth {
                parts[i]["width"] = w
                // 设置面板里手改宽度 = 宽度固定
                parts[i]["isCustomWidth"] = true
            }
            if let h = newHeight { parts[i]["height"] = h }
            if let p = folderPath, !p.isEmpty, type == "portal" {
                parts[i]["folderPath"] = p
            }
            if type == "invoice", let p = resolvedFolder, !p.isEmpty {
                parts[i]["folderPath"] = p
            }
            if type == "portal" {
                parts[i]["viewMode"] = viewMode
            }
            // 外观：整段替换 `style`。
            // 空字典 = 用户按了「恢复默认外观」→ 直接删字段（让分区变回跟随全局），
            // 而不是留个空字典占位置（导出到别的端时是个无意义的 {}）。
            if let st = style {
                if st.isEmpty { parts[i].removeValue(forKey: "style") }
                else {
                    // 只收 `styleKeys` 白名单内的键：面板将来加草稿字段时不会被误写进配置。
                    parts[i]["style"] = st.filter { Config.styleKeys.contains($0.key) }
                }
            }
            raw["partitions"] = parts
        }

        // 尺寸变更立即落到窗口上。
        // 注意重设 origin：AppKit 的 setFrame 以**左下角**为参照，只改 size 会让分区
        // 向下“长”（顶边不动）—— 用户要的是左上角锚定、向右下扩张。
        if (widthChanged || heightChanged), let p = panels.first(where: { $0.partitionID == id }) {
            let scr = p.screen ?? activeScreen()
            let collapsed = config.bool("isCollapsed", of: id)
            let w = CGFloat(config.num("width", of: id))
            let h = CGFloat(config.num("height", of: id))
            let shownH: CGFloat = collapsed ? PartitionMetrics.headerHeight : h
            isProgrammaticMove = true
            p.setSize(width: w, height: shownH)
            p.setFrameOrigin(nativeOrigin(scr, x: CGFloat(config.num("x", of: id)),
                                          y: CGFloat(config.num("y", of: id)),
                                          h: shownH))
            isProgrammaticMove = false
            // 变大后可能顶出屏幕右下角：这里只夹 x/y（不回头改宽高），
            // 否则用户输入 900pt 会被「夹回」成 700pt，看起来像设置没生效。
            ensurePartitionsInBounds()
        }

        if type == "portal" {
            // 目录换了：清掉该分区记住的浏览路径，否则会继续停在旧目录的子路径上
            if folderChanged { portalBrowsePaths.removeValue(forKey: id) }
            startFolderWatching()
            // 通知视图重新 load（比 rebuild 全窗口轻得多，且不闪）
            NotificationCenter.default.post(name: .portalFolderChanged, object: id)
            // 高度是用户在面板里明确改过的不再自适应 —— 否则「设定 300pt」保存后
            // 会被按内容算出来的值立刻覆盖，用户只会看到「设置根本不起作用」。
            if !heightChanged { autoFitHeight(id) }
        }
        saveSoon(0.2)
    }

    /// 系统身份确认会暂时把应用切成普通应用，切回来后把设置面板重新放到前面。
    func revealSettingsPanel() {
        guard let settingsPanel else { return }
        NSApp.activate(ignoringOtherApps: true)
        settingsPanel.makeKeyAndOrderFront(nil)
    }

    func closeSettings() {
        settingsPanel?.close()
        settingsPanel = nil
        // 关掉模态框的同时把「临时提升」一并收掉：用户已经结束了这次交互，
        // 不该让某个分区继续挂在普通窗口层级上。
        deactivateNonPinnedPartitions()
    }

    func updatePartition(_ id: String, key: String, value: Any) {
        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == id }) else { return }
            if Config.styleKeys.contains(key) {
                var st = parts[i]["style"] as? [String: Any] ?? [:]
                st[key] = value
                parts[i]["style"] = st
            } else if key == "title" {
                // ⚠️ 标题 = icon 前缀（2 字符）+ 最多 14 个字符 ⇒ 这里按 **16** 兜底截断。
                // 注释曾写「最多 10 个字符」而代码是 16，属过时注释（已按代码校准）。
                // 真正的「10」在上游：`createPartition` / `applyPartitionSettings` /
                // `PartitionView.commitTitle` / 设置面板共 5 处调用点都先做了 `prefix(10)`。
                // ⇒ 这里只是最后一道防线；改上游的 10 时不必动这里。
                let s = (value as? String) ?? ""
                parts[i]["title"] = String(s.prefix(16))
            } else if key == "folderPath" {
                parts[i]["folderPath"] = value
                // portal 自动标题：当前标题**仍是新建时的默认值**时，才跟着文件夹改名。
                // ⚠️ 这两个哨兵字符串必须与 `createPartition` 的 defaultTitle **逐字一致**，
                // 否则「用户没自定义过标题」这个判据会失效（改默认标题却忘了改这里，
                // 分区就会一直保留旧标题，且没有任何报错）。
                // ⚠️⚠️ `"新便签"` 在 mac 端**任何地方都不存在**（便签默认标题是 `"📝 随手便签"`），
                // 它是一条永不命中的死条件 —— 某次改标题时漏删的。
                // 保留它无害（只是恒不成立），但**不要**以为它在生效；真正的默认标题只有上面那个。
                let title = parts[i]["title"] as? String ?? ""
                if title.isEmpty || title == "📁 映射文件夹" || title == "新便签" {
                    let folderName = ((value as? String) as NSString?)?.lastPathComponent ?? ""
                    if !folderName.isEmpty {
                        parts[i]["title"] = "📁 " + String(folderName.prefix(10))
                    }
                }
            } else {
                parts[i][key] = value
            }
            raw["partitions"] = parts
        }
        // 窗口同步
        if let panel = panels.first(where: { $0.partitionID == id }) {
            switch key {
            case "width", "height":
                panel.setSize(width: CGFloat(config.num("width", of: id)),
                              height: CGFloat(config.num("height", of: id)))
            case "isCollapsed":
                panel.applyCollapsed(config.bool("isCollapsed", of: id),
                                     expandedHeight: CGFloat(config.num("height", of: id)))
            case "isAlwaysOnTop":
                panel.applyPinned(config.bool("isAlwaysOnTop", of: id))
                for (_, tb) in topBars { tb.applyFullScreenAuxiliary(config.hasPinned) }
            case "isLocked":
                panel.applyLocked(isLocked(id))
            default:
                break
            }
        }
        // folderPath 变了要重启文件监听（portal 自动刷新）
        if key == "folderPath" { startFolderWatching() }
        refreshHitTest()
        saveSoon(0.2)
    }

    func updateSetting(_ key: String, value: Any) {
        config.updateUI { raw in
            var s = raw["settings"] as? [String: Any] ?? [:]
            s[key] = value
            raw["settings"] = s
        }
        if key == "autoStart" {
            applyAutoLaunch(value as? Bool ?? false)
        }
        // 顶栏显隐（按屏）变化：按各屏自己的设置重建顶栏集合 + 整屏分区一致平移。
        // ⚠️ 这条是配置文件热重载路径（外部改 json / 另一端的设置面板），
        //    与 UI 入口 setTopBarVisible 必须同口径（都走 shiftPartitions）。
        if key == "topBarByScreen" {
            // topBars 的键就是「改动前各屏顶栏的显隐状态」，用它算新旧边距差。
            let oldVisible = Set(topBars.keys)
            rebuildTopBars()
            for (_, tb) in topBars { tb.orderFrontRegardless() }
            for screen in NSScreen.screens {
                let sid = screen.displayID
                let wasVisible = oldVisible.contains(sid)
                let nowVisible = topBars[sid] != nil
                guard wasVisible != nowVisible else { continue }
                let oldTop = TopBarPanel.topInset + TopBarPanel.height + 16  // 显示态 100
                let newTop = visualTopMargin(for: screen)                     // 隐藏态 = 边界+16
                shiftPartitions(on: screen, yDelta: nowVisible ? oldTop - newTop : newTop - oldTop)
            }
            ensurePartitionsInBounds()
        }
        // 锁定分区位置（按屏）变化：重新应用各分区的可拖动状态
        if key == "lockedByScreen" {
            for p in panels { p.applyLocked(isLocked(p.partitionID)) }
        }
        saveSoon(0.2)
    }

    /// 开机自启（macOS 13+ 用 SMAppService，需打包成 .app 才有效；失败静默）。
    func applyAutoLaunch(_ enable: Bool) {
        guard #available(macOS 13.0, *) else { return }
        do {
            if enable {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("[DeskIsle] 设置开机自启失败（需打包成 .app）: %@", error.localizedDescription)
        }
    }

    // MARK: - 行为

    /// 置顶 / 取消置顶：只改该窗口的 level + collectionBehavior，内容不搬家、零闪烁。
    func setPinned(_ id: String, _ on: Bool) {
        // 置顶改的是窗口层级（可见行为的一部分），同样算「改变」——锁定时一并拦下
        if blockedByLock(id, action: on ? "置顶" : "取消置顶") { return }
        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == id }) else { return }
            parts[i]["isAlwaysOnTop"] = on
            raw["partitions"] = parts
        }
        panels.first(where: { $0.partitionID == id })?.applyPinned(on)
        for (_, tb) in topBars { tb.applyFullScreenAuxiliary(config.hasPinned) }
        saveSoon(0.2)
    }

    /// 折叠 / 展开：只改窗口高度（40 ↔ 原高度），内容不搬家。
    func toggleCollapse(_ id: String) {
        // 折叠会改几何，属于「锁定时不允许做任何改变」的核心一条
        if blockedByLock(id, action: config.bool("isCollapsed", of: id) ? "展开" : "折叠") { return }
        guard let panel = panels.first(where: { $0.partitionID == id }) else { return }
        let collapsed = !config.bool("isCollapsed", of: id)
        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == id }) else { return }
            parts[i]["isCollapsed"] = collapsed
            raw["partitions"] = parts
        }
        let expandedHeight = CGFloat(config.num("height", of: id))
        panel.applyCollapsed(collapsed, expandedHeight: expandedHeight)
        refreshHitTest()
        saveSoon(0.2)
    }

    /// 缩放进行中：更新窗口尺寸 + 静默写配置（节流保存）。
    /// 缩放期间必须临时关掉标题栏拖动（`canDragWindow`）：手柄的手势与窗口拖动
    /// 是两套系统（SwiftUI gesture vs 窗口拖动），不同步关会导致
    /// 「一边改尺寸一边挪位置」互相打架。
    func resizePartition(_ id: String, width: CGFloat, height: CGFloat) {
        guard !isLocked(id) else { return }
        guard let panel = panels.first(where: { $0.partitionID == id }) else { return }
        panel.canDragWindow = false
        panel.setSize(width: width, height: height)
        config.updateQuiet { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == id }) else { return }
            parts[i]["width"] = Int(width.rounded())
            parts[i]["height"] = Int(height.rounded())
            // 用户手动缩放 = 宽度固定：打标，之后档位重映射不再动它
            parts[i]["isCustomWidth"] = true
            raw["partitions"] = parts
        }
        saveSoon(0.4)
    }


    func setResizing(_ id: String, active: Bool) {
        guard let panel = panels.first(where: { $0.partitionID == id }) else { return }
        if active {
            activeResizingID = id
            panel.canDragWindow = false
            panel.ignoresMouseEvents = false
        } else {
            if activeResizingID == id {
                activeResizingID = nil
            }
            panel.applyLocked(isLocked(id))
        }
    }

    /// 获取分区当前在屏幕相对坐标系下的实际 Frame
    func currentPartitionFrame(_ id: String) -> (x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat)? {
        guard let panel = panels.first(where: { $0.partitionID == id }) else { return nil }
        let screen = panel.screen ?? referenceScreen()
        let f = panel.frame
        let topY = screen.frame.origin.y + screen.frame.height - f.origin.y - f.height
        let relX = f.origin.x - screen.frame.origin.x
        return (relX, topY, f.width, f.height)
    }

    /// 从任意边/角缩放：同时改 origin 与 size（配置用左上原点坐标）。
    func resizePartitionFrame(_ id: String, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
        guard !isLocked(id),
              let panel = panels.first(where: { $0.partitionID == id }) else { return }
        let screen = panel.screen ?? referenceScreen()
        activeResizingID = id
        panel.canDragWindow = false
        if panel.ignoresMouseEvents { panel.ignoresMouseEvents = false }
        // 高度下限同样跟随「分区最小高度」（与 PartitionPanel 拖边缩放同一口径）
        let w = max(120, width), h = max(max(64, effectiveMinPartitionHeight(on: screen)), height)
        let o = nativeOrigin(screen, x: x, y: y, h: h)
        // 同上：设置面板 / 外部改宽高走这里，必须显式放行尺寸变更，否则只有 origin 生效。
        panel.applyFramePreservingIntent(
            NSRect(x: o.x, y: o.y, width: w, height: h))
        config.updateQuiet { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == id }) else { return }
            parts[i]["x"] = Int(x.rounded())
            parts[i]["y"] = Int(y.rounded())
            parts[i]["width"] = Int(w.rounded())
            parts[i]["height"] = Int(h.rounded())
            // 用户手动缩放 = 宽度固定（同 resizePartition）
            parts[i]["isCustomWidth"] = true
            raw["partitions"] = parts
        }
    }

    /// 静默更新分区 Frame 坐标与尺寸（拖拽缩放期间高频调用，不触发重渲染）
    func updatePartitionFrameQuiet(_ id: String, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
        activeResizingID = id
        config.updateQuiet { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == id }) else { return }
            parts[i]["x"] = Int(x.rounded())
            parts[i]["y"] = Int(y.rounded())
            parts[i]["width"] = Int(width.rounded())
            parts[i]["height"] = Int(height.rounded())
            // 用户拖边缩放 = 宽度固定（高频路径，节流由 saveSoon 在 finishResize 兜底）
            parts[i]["isCustomWidth"] = true
            raw["partitions"] = parts
        }
    }

    /// 缩放结束：恢复窗口拖动 + 落盘 + 命中检测刷新。
    func finishResize(_ id: String) {
        activeResizingID = nil
        panels.first(where: { $0.partitionID == id })?.applyLocked(isLocked(id))
        // 拖动手势期间是静默更新（不触发重渲染），这里强制刷新一次，
        // 让 SwiftUI 用上新的 width/height——否则内容仍按旧尺寸布局。
        config.updateUI { _ in }
        saveNow()
        refreshHitTest()
    }

    /// 吸附：把分区贴到屏幕边缘或相邻分区边缘（阈值 16，Alt 键跳过）。
    func snapPartition(_ id: String) {
        guard let panel = panels.first(where: { $0.partitionID == id }) else { return }
        let screen = panel.screen ?? referenceScreen()
        let sh = screen.frame.height
        let sw = screen.frame.width

        let f = panel.frame
        // ⚠️ 自身与「相邻分区」必须换算到**同一个坐标系**（屏幕相对、左上原点）。
        // 历史上这里自身用屏幕相对坐标，相邻分区却用 AppKit 全局坐标 ——
        // 二者在非原点屏上相差一个屏幕原点偏移（外接屏 origin 为 (1680, -30)），
        // 导致「外接屏上的分区拖动时吸附不到相邻分区」，只剩屏幕边缘吸附可用。
        let x = f.origin.x - screen.frame.origin.x
        let y = screen.frame.origin.y + sh - f.origin.y - f.height
        let w = f.width
        let h = f.height

        // 只跟**同一块屏**上的分区吸。另一块屏的窗口换算进这块屏的相对坐标后，
        // 会落在原点附近甚至重叠区（外接屏 origin 常为 (1680, -30)），
        // 16pt 阈值会把这边的分区吸到「对面那块屏上其实不相邻」的边上。
        let others: [(x: Double, y: Double, w: Double, h: Double)] = panels
            .filter { $0.partitionID != id && $0.screen?.displayID == screen.displayID }
            .map { o in
                let of = o.frame
                return (x: Double(of.origin.x - screen.frame.origin.x),
                        y: Double(screen.frame.origin.y + sh - of.origin.y - of.height),
                        w: Double(of.width),
                        h: Double(of.height))
            }

        let topM = visualTopMargin(for: screen)
        let snapped = LayoutEngine.snappedPosition(
            x: Double(x), y: Double(y), w: Double(w), h: Double(h),
            screenWidth: Double(sw), screenHeight: Double(sh), others: others,
            topMargin: Double(topM))
        let nx = CGFloat(snapped.x)
        let ny = CGFloat(snapped.y)

        if nx != x || ny != y {
            let targetOrigin = nativeOrigin(screen, x: nx, y: ny, h: h)
            let targetFrame = NSRect(origin: targetOrigin, size: panel.frame.size)
            isProgrammaticMove = true
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(targetFrame, display: true)
            }, completionHandler: { [weak self] in
                self?.isProgrammaticMove = false
            })
            config.updateQuiet { raw in
                guard var parts = raw["partitions"] as? [[String: Any]],
                      let i = parts.firstIndex(where: { ($0["id"] as? String) == id }) else { return }
                parts[i]["x"] = Int(nx.rounded())
                parts[i]["y"] = Int(ny.rounded())
                raw["partitions"] = parts
            }
            saveSoon(0.2)
        }
    }

    /// hover 展开（hoverPeekCollapsed）：折叠分区悬停时临时展开预览。
    /// 不改 config.isCollapsed（折叠状态仍由 toggleCollapse 控制），只是临时改窗口高度；
    /// peek 期间的 didMove 被 isHoverPeeking 抑制，不写配置、不吸附、不保存。
    ///
    /// 展开时只抬到悬停层（低于点击层，高于静止层）。
    /// 光标若已经落在更前面的分区上，被盖住的折叠分区不展开、不抬层。
    /// 收起时：这块正是点击选中的 → 回到点击层，否则回静止层。
    /// 抬层不 makeKey，不抢焦点、不改选区。
    func hoverPeek(_ id: String, expanded: Bool) {
        guard let panel = panels.first(where: { $0.partitionID == id }) else { return }
        if expanded, isPartitionOccluded(id) { return }
        let h = CGFloat(config.num("height", of: id))
        // 层级切换与高度动画必须**同步**启动：applyCollapsed 依赖调用瞬间稳定的
        // frame.height 计算「保持顶部」位移。若改成延迟到下一帧，动画中间态的
        // frame.height 会让位移算错，叠加边界约束后分区会逐次漂移位置。
        // 圆角跳变由「层级先抬好 + 三段式 A 恒定 + B/C 固定几何」共同消除（见 PartitionSections.swift）；
        // 这里只负责层级与高度动画同步启动。
        // 层级切换必须在窗口高度动画**之前**完成（展开/收起两个方向对称）：
        // 改 level 会让 AppKit 重排窗口并打断正在进行的隐式 frame 动画，
        // 收起就会停在中间高度（实测卡在 81pt）。
        if expanded {
            panel.applyHoverPeek(true, restoreAsRaised: false)
        } else {
            panel.applyHoverPeek(false, restoreAsRaised: raisedPanelID == id)
        }
        isHoverPeeking = true
        panel.applyCollapsed(!expanded, expandedHeight: h)
        isHoverPeeking = false
        refreshHitTest()
    }

    /// 「显示/隐藏分区」：只作用于**指定显示器**上的分区（默认 = 光标所在屏）。
    /// 多显示器下每屏独立控制，互不干扰；顶栏显隐由 `topBarByScreen` 按屏控制，不在此联动。
    func toggleGhost(onScreenID sid: CGDirectDisplayID? = nil) {
        let scr = resolvedScreen(sid)
        let target = scr.displayID
        config.toggleScreenHidden(target)
        let list = panels(on: scr)
        if config.isScreenHidden(target) {
            for p in list { p.orderOut(nil) }
        } else {
            for p in list { p.orderFrontRegardless() }
        }
        refreshHitTest()
    }

    func realign(onScreenID sid: CGDirectDisplayID? = nil) {
        // 用「目标屏自己的对齐模式」重排（每屏独立设置）
        let scr = resolvedScreen(sid)
        align(mode: config.alignMode(forScreen: scr.displayID), onScreenID: scr.displayID)
    }

    /// 打开「新建分区」模态框（在指定显示器上创建，默认 = 光标所在屏）。
    func addPartition(onScreenID sid: CGDirectDisplayID? = nil) {
        openNewPartitionModal(onScreenID: sid)
    }

    /// 弹系统文件夹选择器，返回选中的目录路径。
    func selectFolder() -> String? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "选择"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url.path
    }

    /// 按类型创建分区。待办从空列表开始，便签正文为空，提示由界面自己画。
    func createPartition(type: String, folderPath: String?, title: String?,
                         extensions: [String] = [], onScreenID sid: CGDirectDisplayID? = nil) {
        let targetScreen = resolvedScreen(sid)
        let id = UUID().uuidString
        let style: [String: Any] = [:]   // 视觉类滑块已移除，新建分区不再写入 blurAmount/borderRadius 等死字段
        // 默认初始尺寸：宽 defaultPartitionWidth、高 max(默认高度, 最小高度)（均最低 140）。
        // ⚠️ 取较大值而不是直接用默认高度：用户把「最小高度」抬到默认高度之上时，
        // 新建分区若仍按默认高度生成，一落地就违反自己的下限设定（且右键「自适应」后会被撑大）。
        let defaultW = Int(standardPartitionWidth(for: targetScreen))
        let defaultH = Int(max(effectiveDefaultPartitionHeight(on: targetScreen),
                               effectiveMinPartitionHeight(on: targetScreen)))
        let w = CGFloat(defaultW)
        let h = CGFloat(defaultH)
        let slot = findFreeSlot(width: w, height: h, on: targetScreen)

        let defaultTitle: String
        let homeKey = ScreenIdentity.stableKey(forDisplayID: targetScreen.displayID)
        var part: [String: Any] = [
            "id": id, "type": type,
            // 记录所属显示器：坐标是相对该屏的，重启后分区回到这块屏
            "screenId": Int(targetScreen.displayID),
            "screenKey": homeKey,
            // 创建屏：自动路径不得改；仅用户标题栏拖到另一块屏时与 screenKey 一起更新
            "createdScreenKey": homeKey,
            "x": Int(slot.x), "y": Int(slot.y), "width": defaultW, "height": defaultH,
            "isCollapsed": false, "isLocked": false,
            "style": style, "sortBy": "name", "sortOrder": "asc",
            "viewMode": "grid", "files": [], "isAlwaysOnTop": false
        ]
        switch type {
        case "portal":
            defaultTitle = "📁 映射文件夹"
            part["folderPath"] = folderPath ?? ""
        case "todo":
            defaultTitle = "✅ 今日待办清单"
            part["todos"] = [[String: Any]]()
        case "invoice":
            defaultTitle = "🧾 发票归档"
            if let chosen = folderPath, !chosen.isEmpty {
                let dir = (try? InvoiceStore.ensureDirectory(at: chosen))
                part["folderPath"] = dir?.path ?? chosen
            } else {
                let dir = (try? InvoiceStore.createZoneDirectory(
                    appSupport: config.url.deletingLastPathComponent(), partitionID: id))
                part["folderPath"] = dir?.path ?? ""
            }
            part["invoices"] = [[String: Any]]()
            part["invoiceFilter"] = "all"
            part["invoiceSortBy"] = "date"
            part["invoiceSortOrder"] = "desc"
        default:
            defaultTitle = "📝 随手便签"
            part["noteContent"] = ""
        }
        let rawTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedTitle = rawTitle.isEmpty ? defaultTitle : rawTitle
        part["title"] = String(resolvedTitle.prefix(10))

        config.updateUI { raw in
            var parts = raw["partitions"] as? [[String: Any]] ?? []
            parts.append(part)
            raw["partitions"] = parts
        }
        let panel = PartitionPanel(config: config, id: id, screen: targetScreen)
        panels.append(panel)
        panel.orderFrontRegardless()
        addPanelObservers(panel)
        if type == "portal" { startFolderWatching() }
        GlobalSearch.invalidateCache()   // 新分区可能指向一个刚创建/刚选的目录
        // 新建分区后按**该屏自己的对齐方式**自动重排 —— 只重排新分区所在的那块屏幕，
        // 其他显示器上的分区保持原位不动。
        align(mode: config.alignMode(forScreen: targetScreen.displayID),
              onScreenID: targetScreen.displayID)
        saveSoon(0.2)
    }

    /// 删除前确认（Electron 用原生消息框，明示「不删除本地源文件」）。
    /// 统一弹出模态框：置入所有 Space，并**落位到指定屏幕中心**。
    /// ⚠️ `NSAlert` 默认弹在主屏 —— 多显示器下若目标分区在副屏，
    /// 用户会看到「点了没反应」（窗口其实开在另一块屏上）。
    @discardableResult
    func runAlert(_ alert: NSAlert, on screen: NSScreen?) -> NSApplication.ModalResponse {
        let target = screen ?? referenceScreen()
        alert.window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        NSApp.activate(ignoringOtherApps: true)
        alert.window.setFrameOrigin(NSPoint(x: target.frame.midX - alert.window.frame.width / 2,
                                            y: target.frame.midY - alert.window.frame.height / 2))
        return alert.runModal()
    }

    /// 用最近一份历史快照覆盖当前配置。
    /// 当前状态会先被存成一份新快照，所以这一步本身也是可回滚的。
    func restoreLatestHistory() {
        let history = config.availableHistory()
        guard let latest = history.first else {
            let alert = NSAlert()
            alert.messageText = "还没有可用的历史快照"
            alert.informativeText = "快照会在每次保存配置时自动生成（同一分钟内只留一份，最多保留 20 份）。\n改动过设置或拖动分区之后，这里就会出现可恢复的版本。"
            alert.alertStyle = .informational
            alert.addButton(withTitle: "好")
            runAlert(alert, on: nil)
            return
        }

        let stamp = latest.deletingPathExtension().lastPathComponent
        let alert = NSAlert()
        alert.messageText = "恢复到历史快照？"
        alert.informativeText = """
        将用快照 \(stamp) 覆盖当前配置，并立即重建全部分区窗口。
        当前状态会先另存为一份新快照，之后仍可再恢复回来。
        """
        alert.alertStyle = .warning
        alert.addButton(withTitle: "恢复")
        alert.addButton(withTitle: "取消")
        guard runAlert(alert, on: nil) == .alertFirstButtonReturn else { return }

        // ⚠️ forceSnapshot 必须为 true：这里刚刚才发生过一次普通保存（删分区、拖动都会立刻落盘），
        // 走 60s 节流闸门会被判「距上次太近」而不留快照 —— 底没留下，下一步却照样用旧快照覆盖了
        // 当前配置，上面那句「之后仍可再恢复回来」（以及本函数的文档注释）就成了空头承诺。
        saveNow(forceSnapshot: true)   // 把「当前状态」留在历史里，保证本次操作可回滚
        let fm = FileManager.default
        guard let data = try? Data(contentsOf: latest),
              (try? JSONSerialization.jsonObject(with: data)) != nil else {
            NSLog("[DeskIsle] 历史快照不可读: %@", latest.path)
            return
        }
        do {
            try? fm.removeItem(at: config.url)
            try fm.copyItem(at: latest, to: config.url)
        } catch {
            NSLog("[DeskIsle] 恢复历史快照失败: %@", error.localizedDescription)
            return
        }
        config.load()
        rebuild()
        showAll()
        NSLog("[DeskIsle] 已从历史快照恢复: %@", latest.lastPathComponent)
    }

    func confirmRemovePartition(_ id: String) {
        if blockedByLock(id, action: "删除") { return }
        let title = config.str("title", of: id) ?? "该分区"
        let alert = NSAlert()
        let type = config.str("type", of: id) ?? ""
        alert.messageText = "移除分区「\(title)」？"
        if type == "invoice" {
            let folder = config.str("folderPath", of: id) ?? ""
            alert.informativeText = folder.isEmpty
                ? "可以只移除分区并保留已归档的发票文件，也可以连同该分区目录里的文件一起删除。"
                : "可以只移除分区并保留已归档的发票文件，也可以连同该分区目录里的文件一起删除。\n归档位置：\(folder)"
            alert.addButton(withTitle: "只移除分区")
            alert.addButton(withTitle: "同时删除文件")
            alert.addButton(withTitle: "取消")
        } else {
            alert.informativeText = "仅从 DeskIsle 中解绑，不会删除本地源文件。"
            alert.addButton(withTitle: "移除分区")
            alert.addButton(withTitle: "取消")
        }
        alert.alertStyle = .warning
        // 落位到分区所在屏幕（NSAlert 默认弹在主屏，多显示器下会「看不见」）
        let aScreen = panels.first(where: { $0.partitionID == id })?.screen
        let response = runAlert(alert, on: aScreen)
        if type == "invoice" {
            if response == .alertFirstButtonReturn {
                let folder = config.str("folderPath", of: id) ?? ""
                removePartition(id, deleteInvoiceFiles: false)
                if !folder.isEmpty {
                    let kept = NSAlert()
                    kept.messageText = "发票文件已保留"
                    kept.informativeText = "归档位置：\(folder)"
                    kept.addButton(withTitle: "打开")
                    kept.addButton(withTitle: "好")
                    if runAlert(kept, on: aScreen) == .alertFirstButtonReturn {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder)])
                    }
                }
            } else if response == .alertSecondButtonReturn {
                removePartition(id, deleteInvoiceFiles: true)
            }
            return
        }
        guard response == .alertFirstButtonReturn else { return }
        removePartition(id)
    }

    func removePartition(_ id: String, deleteInvoiceFiles: Bool = false) {
        if deleteInvoiceFiles, config.str("type", of: id) == "invoice",
           let path = config.str("folderPath", of: id), !path.isEmpty {
            let names = config.invoices(of: id).compactMap { $0["fileName"] as? String }
            try? InvoiceStore.deleteZoneFiles(at: path, appSupport: config.url.deletingLastPathComponent(), fileNames: names)
        }
        portalBrowsePaths.removeValue(forKey: id)   // 顺手清掉浏览路径的内存记录
        config.updateUI { raw in
            raw["partitions"] = (raw["partitions"] as? [[String: Any]] ?? []).filter { ($0["id"] as? String) != id }
        }
        // 分区集合变了：视图侧缓存（徽标计数等）整批作废
        config.invalidateAllViewCaches()
        if let i = panels.firstIndex(where: { $0.partitionID == id }) {
            removePanelObservers(panels[i])
            panels[i].close()
            panels.remove(at: i)
            if raisedPanelID == id { raisedPanelID = nil }
        }
        for (_, tb) in topBars { tb.applyFullScreenAuxiliary(config.hasPinned) }
        startFolderWatching()   // 重建探测目标，移掉被删分区的残留监听
        GlobalSearch.invalidateCache()   // 搜索的目录缓存可能仍留着这个已删分区的文件
        saveSoon(0.2)
    }

    // MARK: - 配置备份（导出 / 导入）

    func exportConfigBackup() {
        saveNow()
        let fmt = DateFormatter(); fmt.dateFormat = "yyyy-MM-dd"
        let name = "deskisle_backup_\(fmt.string(from: Date())).json"
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [.json]
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let dst = panel.url else { return }
        try? FileManager.default.copyItem(at: config.url, to: dst)
        NSWorkspace.shared.activateFileViewerSelecting([dst])
    }

    func importConfigBackup() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.json]
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let src = panel.url,
              let data = try? Data(contentsOf: src),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let parts = obj["partitions"] as? [[String: Any]] else {
            let alert = NSAlert()
            alert.messageText = "导入失败"
            alert.informativeText = "文件解析失败，未做任何改动。"
            alert.runModal()
            return
        }
        config.updateUI { raw in
            raw["partitions"] = parts
            if let s = obj["settings"] as? [String: Any] {
                var merged = raw["settings"] as? [String: Any] ?? [:]
                for (k, v) in s { merged[k] = v }
                raw["settings"] = merged
            }
        }
        // 分区集合整个换了：视图侧缓存要一起作废，
        // 否则列表会继续显示导入前那份配置里的旧条目（缓存键没变 → 命中旧缓存）
        config.invalidateAllViewCaches()
        rebuild()
        showAll()
        GlobalSearch.invalidateCache()   // 分区集合整个换了，搜索的目录缓存全部作废
        if let str = config.globalShortcutPersisted, let sc = Shortcut(persisted: str) {
            _ = installHotkey(sc)
        }
        // 导入的配置里可能带着另一套搜索热键，一并生效（否则界面显示的和实际按的不同）
        if let str = config.searchShortcutPersisted, let sc = Shortcut(persisted: str) {
            _ = installSearchHotkey(sc)
        }
        saveNow()
    }

    // MARK: - 分区锁定

    /// 任一锁定生效（全局排版锁 or 本分区锁）→ 禁止拖动/缩放、隐藏缩放手柄。
    /// 分区是否被锁定 = **它所在显示器**的「锁定分区位置」 ‖ 分区自身的 `isLocked`。
    /// 全局锁按屏独立，所以这里要看分区所在屏，而不是某个全局开关。
    func isLocked(_ id: String) -> Bool {
        if let scr = panels.first(where: { $0.partitionID == id })?.screen,
           config.isScreenLocked(scr.displayID) {
            return true
        }
        return config.bool("isLocked", of: id)
    }

    func togglePartitionLock(_ id: String) {
        let next = !config.bool("isLocked", of: id)
        updatePartition(id, key: "isLocked", value: next)
    }

    // MARK: - 分区密码（隐私遮挡）


    /// 该分区当前是否被密码遮挡（与「位置锁 isLocked」是两套独立机制）。
    func isPasscodeLocked(_ id: String) -> Bool {
        passcodeState.isLocked(id, config: config)
    }

    /// 设置 / 修改 PIN：随机盐 → PBKDF2 哈希落配置（不落明文）+ 明文存本机钥匙串供忘记时确认身份。
    /// 用 `updateQuiet` 避免触发全分区 body 重算（解锁态由 passcodeState 自己驱动刷新）。
    func setPasscode(_ id: String, pin: String) -> Bool {
        guard PasscodeHash.isValidPin(pin) else { return false }
        var salt = [UInt8](repeating: 0, count: PasscodeHash.saltByteCount)
        for i in salt.indices { salt[i] = UInt8.random(in: 0...255) }
        let hash = PasscodeHash.encode(pin: pin, salt: salt)
        config.updateQuiet { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == id }) else { return }
            parts[i]["passcodeHash"] = hash
            raw["partitions"] = parts
        }
        saveNow()
        PasscodeRecovery.store(pin, for: id)
        passcodeState.lockAfterSet(id)
        return true
    }

    /// 移除密码前必须校验当前 PIN：输错走 `verify` 的失败计数 / 递增锁定，防暴力破解；
    /// 校验通过才真正清掉哈希 + 令牌 + 会话态。设置面板直接调它，不再有裸移除入口。
    @discardableResult
    func verifyAndRemovePasscode(_ id: String, pin: String) -> PasscodeState.VerifyResult {
        let result = passcodeState.verify(pin, for: id, config: config)
        guard case .ok = result else { return result }
        removePasscode(id)
        return .ok
    }

    /// 移除密码：删哈希 + 删钥匙串令牌 + 清会话态。
    func removePasscode(_ id: String) {
        config.updateQuiet { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == id }) else { return }
            parts[i]["passcodeHash"] = nil
            raw["partitions"] = parts
        }
        saveNow()
        PasscodeRecovery.remove(for: id)
        passcodeState.forget(id)
    }

    /// 校验 PIN（供内容区密码框调用）。
    @discardableResult
    func verifyPasscode(_ id: String, pin: String) -> PasscodeState.VerifyResult {
        passcodeState.verify(pin, for: id, config: config)
    }

    /// 旧路径：从系统钥匙串取回 PIN 并解锁。UI 已改走重设，保留兼容调用。
    @discardableResult
    func recoverPasscode(_ id: String) -> Bool {
        guard let pin = PasscodeRecovery.load(for: id) else { return false }
        let result = passcodeState.verify(pin, for: id, config: config)
        if case .ok = result { return true }
        return false
    }

    /// 本机恢复记录是否存在。只用来判定「能否免系统确认进入重设」，绝不回显旧 PIN。
    func hasPasscodeRecovery(_ id: String) -> Bool {
        PasscodeRecovery.load(for: id) != nil
    }

    /// 忘记密码后的重设：写新哈希、覆盖本机恢复记录、清失败态并保持遮挡。
    @discardableResult
    func resetPasscode(_ id: String, pin: String) -> Bool {
        setPasscode(id, pin: pin)
    }

    // MARK: - 锁定拦截（锁定时不允许做任何改变）

    /// 被锁定时统一拦截：**弹一句结果提示 + 返回 true**，调用方直接 `return`。
    ///
    /// **拦截范围**（锁定 = 分区本身不可改）：
    /// 拖动、缩放（已在 `PartitionPanel` 层拦掉）、置顶、折叠/展开、高度自适应、
    /// 行内重命名、分区设置面板、删除，以及托盘菜单与批量操作里的同类条目。
    ///
    /// **不拦截**（属于「分区内容区的日常使用」，不是改分区自己）：
    /// 解锁本身、便签正文编辑、待办勾选与增删、排序与网格/列表切换、分区内文件拖出。
    /// 这条界线是刻意划的 —— 锁的目的防的是「手滑把分区挪了/缩了/折叠了」，
    /// 不是把分区变成只读板砖。
    ///
    /// - Parameter action: 用户能读懂的动作名（如「折叠/展开」），会拼进提示语里 ——
    ///   只说「已锁定」用户不知道**哪件事**没做成，会以为是自己点歪了。
    @discardableResult
    func blockedByLock(_ id: String, action: String) -> Bool {
        guard isLocked(id) else { return false }
        presentLockedHint(id, action: action)
        return true
    }

    /// 锁定时点任何功能按钮的提示。**要说清是哪一层锁** ——
    /// 分区锁和屏幕锁的解法完全不同，只提示「已锁定」会把用户引到解不开的地方。
    func presentLockedHint(_ id: String, action: String) {
        let screenLocked = panels.first(where: { $0.partitionID == id })?.screen
            .map { config.isScreenLocked($0.displayID) } ?? false
        let partitionLocked = config.bool("isLocked", of: id)

        let text: String
        let detail: String
        if screenLocked && partitionLocked {
            text = "本屏与分区均已锁定，无法\(action)"
            detail = "请先解锁本屏，再点标题栏的 🔓 解锁分区"
        } else if screenLocked {
            text = "本屏已锁定，无法\(action)"
            detail = "请先在导航栏或托盘菜单解锁本屏"
        } else {
            text = "分区已锁定，无法\(action)"
            detail = "请先点击标题栏的 🔓 解锁该分区"
        }

        let panel = panels.first(where: { $0.partitionID == id })
        Toast.shared.show(text, detail: detail, icon: "lock.fill",
                          on: panel?.screen, above: panel?.frame)
    }

    /// 批量 / 全局操作里被锁定的分区**静默跳过**，只提示一次总数 ——
    /// 逐个弹提示会把界面刷屏，用户反而看不清到底哪些没生效。
    func noteSkippedLocked(_ count: Int, action: String) {
        guard count > 0 else { return }
        Toast.shared.show("已跳过 \(count) 个锁定分区",
                          detail: "解锁后才会\(action)",
                          icon: "lock.fill",
                          on: activeScreen())
    }

    /// 本屏分区里被锁定的那几个（供 `autoFitAll` / 批量操作跳过）。
    func lockedOnes(_ ids: [String]) -> [String] { ids.filter { isLocked($0) } }

}
