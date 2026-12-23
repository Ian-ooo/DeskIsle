import AppKit
import ApplicationServices
import Carbon
import SwiftUI
import ServiceManagement
import DeskIsleCore
import DeskIsleLayout

extension AppDelegate {
    // MARK: - 托盘

    func setupStatusItem() {
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "DeskIsle")
        let menu = NSMenu()

        // 品牌标牌（disabled，仅作视觉标牌，对齐 Electron 托盘第一项）
        let brand = NSMenuItem(title: "DeskIsle 桌岛", action: nil, keyEquivalent: "")
        brand.isEnabled = false
        menu.addItem(brand)
        menu.addItem(.separator())

        // 1. 新建分区 / 全局搜索
        menu.addItem(item("新建分区...", #selector(addMenu)))
        menu.addItem(item("全局搜索...　\(searchShortcut.display)", #selector(menuSearch)))

        menu.addItem(.separator())

        // 2. 显示 / 隐藏分区（视图型：点击不收起菜单）
        // 显隐项作用于**光标所在屏**（多显示器下每屏独立），勾选态反映该屏当前状态
        let hideView = ToggleMenuItemView(title: "显示 / 隐藏分区",
                                          isOn: !config.isScreenHidden(activeScreen().displayID)) { [weak self] in
            self?.toggleGhost()
            self?.syncStickyViews()
        }
        hidePartitionView = hideView
        let hideItem = NSMenuItem()
        hideItem.view = hideView
        menu.addItem(hideItem)

        // 3. 锁定分区位置（视图型：点击不收起菜单，标签固定不变）
        let lockView = ToggleMenuItemView(title: "锁定分区位置", isOn: isLayoutLocked) { [weak self] in
            self?.toggleLock()
            self?.syncStickyViews()
        }
        self.lockView = lockView
        let lockItem = NSMenuItem()
        lockItem.view = lockView
        menu.addItem(lockItem)

        // 4. 分区排版对齐（子菜单：三个对齐为视图型点击不收起；重新对齐/自适应为执行型）
        let align = NSMenuItem(title: "分区排版对齐", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        let modes: [(String, String)] = [("top", "顶部横向排序"), ("left", "左侧纵向对齐"),
                                         ("right", "右侧纵向对齐")]
        for (mode, label) in modes {
            let v = ToggleMenuItemView(title: label, isOn: alignMode == mode) { [weak self] in
                self?.align(mode: mode)
                self?.syncStickyViews()
            }
            alignViews[mode] = v
            let it = NSMenuItem()
            it.view = v
            sub.addItem(it)
        }
        sub.addItem(.separator())
        sub.addItem(item("重新对齐分区", #selector(menuRealign(_:))))
        sub.addItem(item("所有分区自适应高度", #selector(menuAutoFitAll(_:))))
        align.submenu = sub
        menu.addItem(align)

        // 4b. 布局预设（子菜单条目在 menuNeedsUpdate 里按**光标所在屏**动态重建）
        let presetRoot = NSMenuItem(title: "布局预设", action: nil, keyEquivalent: "")
        let presetMenu = NSMenu()
        presetMenu.delegate = self
        presetRoot.submenu = presetMenu
        layoutPresetMenu = presetMenu
        menu.addItem(presetRoot)

        // 5. 显示顶部导航栏（视图型：点击不收起菜单；只切换主屏，副屏没有顶栏）
        let primaryID = CGMainDisplayID()
        let topBarView = ToggleMenuItemView(
            title: "显示顶部导航栏",
            isOn: config.showTopBar(forScreen: primaryID)
        ) { [weak self] in
            guard let self else { return }
            let sid = CGMainDisplayID()
            self.setTopBarVisible(!self.config.showTopBar(forScreen: sid), onScreenID: sid)
            self.syncStickyViews()
        }
        self.topBarView = topBarView
        let topBarItem = NSMenuItem()
        topBarItem.view = topBarView
        menu.addItem(topBarItem)
        menu.addItem(.separator())

        // 6. 全局设置与备份
        menu.addItem(item("全局设置与备份...", #selector(openGlobalSettingsMenu)))
        menu.addItem(.separator())

        // 7. 退出 DeskIsle
        menu.addItem(item("退出 DeskIsle", #selector(quit)))
        menu.delegate = self
        // ⚠️ 多显示器下**不能**用 `status.menu = menu`：菜单由 AppKit 自行定位，
        // 在「先点过另一块屏」之后可能把菜单弹到那块屏上（实测：点 A 屏图标却弹在 B 屏）。
        // 改为自定义弹出，并以**状态栏按钮本身**为参照定位，菜单必定出现在图标所在菜单栏下方。
        self.statusMenu = menu
        status.button?.target = self
        status.button?.action = #selector(statusButtonClicked(_:))
        status.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = status
    }

    /// 点击菜单栏图标：同步勾选态后，按**光标所在屏**定位弹出菜单（多显示器锁定到被点的那块屏）。
    @objc func statusButtonClicked(_ sender: NSStatusBarButton) {
        guard let menu = statusMenu else { return }
        syncStickyViews()
        NSApp.activate(ignoringOtherApps: true)
        // ⚠️ 多显示器下**不能**用 `sender.window` 定位：
        // 状态栏按钮的窗口属于「当前活跃屏」，点另一块屏的图标会先触发活跃屏切换，
        // 而本回调执行时窗口还没搬过去（实测日志：鼠标已在 B 屏 x=2792，窗口坐标仍是 A 屏的 853），
        // 于是菜单被算到上一块屏上 —— 这就是「点 B 屏图标却弹在 A 屏/干脆不弹」的根因。
        // 改为以**光标所在屏**的菜单栏为基准、在屏幕坐标系中定位。
        let anchor = menuAnchorPoint(for: sender)
        menu.popUp(positioning: nil, at: anchor, in: nil)
        // 兜底：若 mouseUp 被菜单跟踪循环吃掉，按钮可能残留「选中」高亮态，手动清掉。
        sender.highlight(false)
    }

    /// 状态栏菜单锚点（**屏幕坐标系**，左下原点）。
    ///
    /// 以**光标所在屏**为准，不依赖状态栏按钮窗口的坐标 —— 多显示器下点击另一块屏的图标时，
    /// 该窗口仍停留在上一块屏（系统先切活跃屏，回调早于窗口搬运），用它会算到错误的屏上。
    func menuAnchorPoint(for sender: NSStatusBarButton) -> NSPoint {
        let mouse = NSEvent.mouseLocation
        // 点击刚发生，光标必然落在被点的图标上 → 光标所在屏就是用户要操作的那块屏
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? activeScreen()
        // x：状态项左缘（原生菜单与状态项左对齐），由图标宽度反推光标下的图标左缘
        let iconWidth = sender.bounds.width > 0 ? sender.bounds.width : 24
        var x = mouse.x - iconWidth / 2
        // 兜底：菜单（≈200pt 宽）整体不越出本屏
        let menuWidth: CGFloat = 200
        x = min(x, screen.frame.maxX - menuWidth - 8)
        x = max(x, screen.frame.minX + 8)
        // y：菜单栏下沿再下移 6pt，使菜单紧贴菜单栏底部
        return NSPoint(x: x, y: screen.visibleFrame.maxY - 6)
    }

    @objc func addMenu() { addPartition() }
    @objc func menuSearch() { openGlobalSearch() }
    @objc func openGlobalSettingsMenu() { openGlobalSettings() }
    @objc func quit() { saveNow(); NSApp.terminate(nil) }
    @objc func menuAutoFitAll(_ s: NSMenuItem) { autoFitAll() }

    /// 光标所在显示器的对齐模式（托盘菜单高亮、快捷键等全局入口以此为准）。
    /// 多显示器下对齐模式**按屏独立**，见 `Config.alignMode(forScreen:)`。
    var alignMode: String { config.alignMode(forScreen: activeScreen().displayID) }
    /// 光标所在显示器的「锁定分区位置」状态（托盘菜单以此为准，多屏独立）。
    var isLayoutLocked: Bool { config.isScreenLocked(activeScreen().displayID) }

    /// 把视图型切换项的勾选态与 config 对齐（菜单打开前 + 每次切换后调用）。
    /// 一律按**光标所在屏**取值 —— 除「全局设置与备份」外，所有操作都是按屏的。
    func syncStickyViews() {
        let sid = activeScreen().displayID
        hidePartitionView?.isOn = !config.isScreenHidden(sid)
        lockView?.isOn = config.isScreenLocked(sid)
        for (mode, v) in alignViews { v.isOn = (config.alignMode(forScreen: sid) == mode) }
        topBarView?.isOn = config.showTopBar(forScreen: CGMainDisplayID())
    }

    /// 菜单打开前同步勾选态（NSMenuDelegate），并按当前屏重建「布局预设」子菜单。
    func menuNeedsUpdate(_ menu: NSMenu) {
        syncStickyViews()
        if menu === layoutPresetMenu { rebuildLayoutPresetMenu(menu) }
    }

    /// 重建「布局预设」子菜单。
    ///
    /// 每次打开都重建而不是启动时一次建好：预设是**按屏**的，而菜单归属的屏幕取决于
    /// 用户点了哪块屏的图标（光标所在屏），启动时根本不知道。条目数量也随增删变化。
    func rebuildLayoutPresetMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        let sid = activeScreen().displayID
        let presets = config.layoutPresets(forScreen: sid)

        if presets.isEmpty {
            let empty = NSMenuItem(title: "（本屏暂无预设）", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            let fmt = DateFormatter()
            fmt.dateFormat = "MM-dd HH:mm"
            for p in presets {
                let label = "\(p.name)　·　\(p.entries.count) 个分区　·　\(fmt.string(from: p.savedAt))"
                menu.addItem(item(label, #selector(menuApplyPreset(_:)), p.key))
            }
            menu.addItem(.separator())
            // 删除项放二级菜单，避免主菜单被「预设 × 删除」撑成两倍长
            let delRoot = NSMenuItem(title: "删除预设", action: nil, keyEquivalent: "")
            let delMenu = NSMenu()
            for p in presets {
                delMenu.addItem(item(p.name, #selector(menuDeletePreset(_:)), p.key))
            }
            delRoot.submenu = delMenu
            menu.addItem(delRoot)
            menu.addItem(.separator())
        }
        menu.addItem(item("保存当前布局为预设...", #selector(menuSavePreset(_:))))
    }

    @objc func menuSavePreset(_ s: NSMenuItem) {
        let sid = activeScreen().displayID
        let alert = NSAlert()
        alert.messageText = "保存当前布局为预设"
        alert.informativeText = "记录这块显示器上所有分区的位置与尺寸，以及当前的对齐方式。\n同名的预设会被覆盖。"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.focusRingType = .none
        field.placeholderString = "如：工作 / 阅读 / 演示"
        let existing = config.layoutPresets(forScreen: sid)
        field.stringValue = existing.first?.name ?? "布局 \(existing.count + 1)"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard runAlert(alert, on: activeScreen()) == .alertFirstButtonReturn else { return }
        if saveLayoutPreset(named: field.stringValue, onScreenID: sid) == nil {
            NSLog("[DeskIsle] 布局预设保存失败：名称为空或本屏没有分区")
        }
    }

    @objc func menuApplyPreset(_ s: NSMenuItem) {
        guard let key = s.representedObject as? String,
              let preset = config.allLayoutPresets.first(where: { $0.key == key }) else { return }
        applyLayoutPreset(preset)
    }

    @objc func menuDeletePreset(_ s: NSMenuItem) {
        guard let key = s.representedObject as? String,
              let preset = config.allLayoutPresets.first(where: { $0.key == key }) else { return }
        deleteLayoutPreset(preset)
    }

    // MARK: - 菜单项辅助

    func item(_ title: String, _ sel: Selector, _ id: String? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: "")
        i.target = self
        i.representedObject = id
        return i
    }

    @objc func menuRealign(_ s: NSMenuItem) { realign() }

    func setViewMode(_ id: String, _ mode: String) {
        // 刻意**不**做锁定拦截：视图/排序属于「分区内容区的日常使用」，
        // 与标题栏那排功能图标不是一类东西。见 blockedByLock 的说明。
        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == id }) else { return }
            parts[i]["viewMode"] = mode
            raw["partitions"] = parts
        }
        // 两种视图的行高差好几倍（网格 tile 74 / 列表 28），切过去不重算高度的话，
        // 用户看到的是「切完要么被裁掉大半、要么底下空一大截」——还得再手动点一次自适应。
        // 这里只调高度、保留用户拖好的宽度（同「所有分区自适应高度」的口径）。
        // ⚠️ 锁定的分区跳过重算：本函数刻意不拦锁定（视图属于日常使用），
        // 若照常调 autoFitHeight 会被 blockedByLock 弹一次「自适应高度」提示，很突兀。
        if !isLocked(id) { autoFitHeight(id) }
        saveSoon(0.2)
    }

    /// 「锁定分区位置」：只作用于**指定显示器**上的分区（默认 = 光标所在屏）。
    /// 多显示器下每屏独立锁定，互不影响。
    func toggleLock(onScreenID sid: CGDirectDisplayID? = nil) {
        let scr = resolvedScreen(sid)
        let target = scr.displayID
        let locked = !config.isScreenLocked(target)
        config.setScreenLocked(target, locked)
        applyLock(locked, to: scr)
        saveSoon(0.2)
    }

    /// 把「锁定分区位置」状态应用到指定显示器上的全部分区（叠加分区自身的 isLocked）。
    func applyLock(_ locked: Bool, to screen: NSScreen) {
        for p in panels(on: screen) {
            p.applyLocked(locked || config.bool("isLocked", of: p.partitionID))
        }
        refreshHitTest()
    }

    /// 显示 / 隐藏主屏顶部导航栏。传入的屏幕不是主屏时直接忽略。
    func setTopBarVisible(_ visible: Bool, onScreenID sid: CGDirectDisplayID? = nil) {
        let primaryID = CGMainDisplayID()
        if let sid, sid != primaryID { return }
        guard let scr = screen(id: primaryID) else { return }
        let target = scr.displayID
        // ⚠️ 新旧边距必须在改配置的前后分别取 —— 差值就是分区该平移的量：
        //   隐藏 = (顶部边界+16) - 100 < 0，上移；显示 = 100 - (顶部边界+16) > 0，下移。
        let oldTop = visualTopMargin(for: scr)
        config.setShowTopBar(visible, forScreen: target)
        let newTop = visualTopMargin(for: scr)

        if visible {
            if topBars[target] == nil { topBars[target] = makeTopBar(for: scr) }
            topBars[target]?.orderFrontRegardless()
        } else {
            topBars[target]?.close()
            topBars.removeValue(forKey: target)
        }
        // 整屏所有分区一致平移同一 delta（保住用户摆好的相对布局）并写入配置。
        // 这是用户改顶栏显隐，不是系统事件。
        shiftPartitions(on: scr, yDelta: newTop - oldTop)
        // 平移后再做窗口级越界夹取（不写配置；持久位移已由 shiftPartitions 落盘）
        ensurePartitionsInBounds()
        refreshHitTest()
        saveSoon(0.2)
    }

    /// 顶栏显隐时把**目标屏的全部分区**沿 y 平移 `delta`，使用 `LayoutEngine.topBarShift`
    /// 夹进新边距下的可用带（与 Windows 同源）。折叠分区按实际显示高 40 夹取。
    func shiftPartitions(on screen: NSScreen, yDelta delta: CGFloat) {
        guard delta != 0 else { return }
        let band = visibleBand(on: screen)
        let top = visualTopMargin(for: screen)
        let ids = partitionIDs(on: screen)
        var changed: [(String, CGFloat)] = []
        config.updateQuiet { raw in
            guard var parts = raw["partitions"] as? [[String: Any]] else { return }
            for id in ids {
                guard let i = parts.firstIndex(where: { ($0["id"] as? String) == id }) else { continue }
                let y = Config.num(parts[i]["y"])
                let collapsed = (parts[i]["isCollapsed"] as? Bool) ?? false
                let displayH = collapsed ? Double(PartitionMetrics.headerHeight) : Config.num(parts[i]["height"])
                let ny = LayoutEngine.topBarShift(
                    y: y, delta: Double(delta), top: Double(top),
                    visibleHeight: Double(band.bottom), h: displayH)
                if abs(ny - y) > 0.5 {
                    parts[i]["y"] = Int(ny.rounded())
                    changed.append((id, CGFloat(ny)))
                }
            }
            raw["partitions"] = parts
        }
        guard !changed.isEmpty else { return }
        isProgrammaticMove = true   // 抑制 didMove 的磁吸副作用
        for (id, ny) in changed {
            guard let p = panels.first(where: { $0.partitionID == id }) else { continue }
            let h: CGFloat
            if let idx = (config.partitions.firstIndex { ($0["id"] as? String) == id }) {
                let part = config.partitions[idx]
                h = (part["isCollapsed"] as? Bool) == true
                    ? CGFloat(PartitionMetrics.headerHeight) : CGFloat(Config.num(part["height"]))
            } else { h = p.frame.height }
            let o = nativeOrigin(screen, x: CGFloat(config.num("x", of: id)), y: ny, h: h)
            p.setFrame(NSRect(origin: o, size: p.frame.size), display: true)
        }
        isProgrammaticMove = false
    }

    /// 分区对齐（对齐 Electron 的 alignPartitions）：
    /// top=顶部横向、left=左侧纵向、right=右侧纵向。
    /// ⚠️ 曾经的第四种 grid=网格平铺已下线：它与 top 的排布差异极小（都贴顶、都按列均分），
    /// 却多一套行优先的特殊分支。老配置里存着的 "grid" 由 `LayoutEngine.alignPlacements`
    /// 的 default 分支自动回退成 top。
    /// 只调整位置（x/y），不改变任何分区的宽高。
    /// **只重排指定显示器上的分区**（默认 = 光标所在屏），其他屏的分区完全不受影响。
    func align(mode: String, onScreenID sid: CGDirectDisplayID? = nil) {
        let screen = resolvedScreen(sid)
        // 真实视觉等距对称：顶层分区距离导航栏底部的可见间隙 = 导航栏距离菜单栏下沿的可见间隙
        let top: CGFloat = visualTopMargin(for: screen)
        let sw = screen.frame.width
        let sh = screen.frame.height
        // ⚠️ `sh` 是 frame.height（含 Dock / 菜单栏），而 bottomInset 的固定默认 40
        // 只够普通留白、不够 Dock 占用。主屏实测 Dock 高 60 ⇒ 排出来的最后一条
        // 底边会压进 Dock，系统再把它夹上去但配置没改：视觉间距从 16 掉到几pt，
        // 之后再点自适应又会按旧配置把整窗上移。这里把真实遮挡换算成底部留白
        // （副屏无遮挡 ⇒ 退化为 gap=16），让布局的可用高与 autoFitHeight 同一口径。
        let bottomInset = Double(sh - visibleBand(on: screen).bottom) + Double(Layout.gap)

        // 读序怎么定、为什么 left/right 必须互为镜像、`top` 为何要脱离几何 ——
        // 这些踩坑注释已随逻辑一起搬进 `LayoutEngine.alignPlacements`（纯函数，
        // 于是它能被单测与跨端对拍覆盖；原先写在这里时 executable target 无法被测试导入）。
        // 本方法只剩一件事：把配置翻译成输入项。
        //
        // 仅取本屏分区：多显示器下各屏独立排版。
        let items = panels(on: screen).map { p -> LayoutEngine.AlignItem in
            let id = p.partitionID
            return LayoutEngine.AlignItem(
                id: id,
                x: config.num("x", of: id),
                y: config.num("y", of: id),
                width: config.num("width", of: id),
                height: config.num("height", of: id),
                isCollapsed: config.bool("isCollapsed", of: id),
                index: config.index(of: id) ?? 0)
        }

        // 坐标解算交给纯函数（LayoutEngine）—— 既可单测，也保证与拖动吸附共用同一套基准
        let placements = LayoutEngine.alignPlacements(
            items: items, mode: mode,
            screenWidth: Double(sw), screenHeight: Double(sh), top: Double(top),
            maxColumns: config.maxColumns,
            defaultWidth: Double(standardPartitionWidth(for: screen)),
            topHeightOrder: config.topHeightOrder,
            bottomInset: bottomInset)

        let coords: [(id: String, x: Double, y: Double, w: Double, h: Double)] = placements.map {
            (id: $0.id, x: $0.x, y: $0.y, w: $0.width, h: $0.height)
        }
        applyPlacements(coords, on: screen, alignMode: mode)
    }

    /// 把一批「屏幕相对坐标」同时落到配置与真实窗口上。
    ///
    /// `align(mode:)` 与「应用布局预设」共用这一段：折叠高度怎么算、程序化移动标志何时置位、
    /// 「坐标没变就跳过 setFrame」这些细节，若两条路径各写一份，迟早会漂移出
    /// 「点对齐时窗口抖一下」「折叠分区在预设里高度算错」这类只出现在某一条路径上的怪问题。
    ///
    /// - Parameter alignMode: 非 nil 时记录为**该屏**的对齐模式。预设应用时传预设里存的那个，
    ///   否则顶栏高亮态会与实际布局不符。
    func applyPlacements(_ coords: [(id: String, x: Double, y: Double, w: Double, h: Double)],
                                 on screen: NSScreen,
                                 alignMode: String? = nil) {
        guard !coords.isEmpty else { return }

        // 记录本屏的对齐模式（多显示器下每屏独立，写在 alignModeByScreen）
        if let alignMode { config.setAlignMode(alignMode, forScreen: screen.displayID) }

        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]] else { return }
            for c in coords {
                if let i = parts.firstIndex(where: { ($0["id"] as? String) == c.id }) {
                    parts[i]["x"] = Int(c.x.rounded())
                    parts[i]["y"] = Int(c.y.rounded())
                    parts[i]["width"] = Int(c.w.rounded())
                    parts[i]["height"] = Int(c.h.rounded())
                    // 对齐 / 布局预设把宽度归回标准列宽 → 解除「手动固定」标记
                    parts[i].removeValue(forKey: "isCustomWidth")
                }
            }
            raw["partitions"] = parts
        }
        // 程序重排：移动窗口期间置位，避免 didMove 触发「拖动停止后吸附」把刚排好的坐标改写偏
        isProgrammaticMove = true
        // 只移动本屏分区（其他显示器上的分区保持原位）
        for p in panels(on: screen) {
            let id = p.partitionID
            let nx = config.num("x", of: id); let ny = config.num("y", of: id)
            let nw = config.num("width", of: id); let nh = config.num("height", of: id)
            let collapsed = config.bool("isCollapsed", of: id)
            // 折叠分区：窗口实际高 40（标题栏），定位用 40 保证左边/顶部正确；
            // 布局占位（上面 curY 累加）仍用展开高度，下方分区以「展开后底部」为基准。
            let displayH: CGFloat = collapsed ? PartitionMetrics.headerHeight : CGFloat(nh)
            let targetOrigin = nativeOrigin(screen, x: CGFloat(nx), y: CGFloat(ny), h: displayH)
            let targetSize = NSSize(width: CGFloat(nw), height: displayH)
            let curOrigin = p.frame.origin
            let curSize = p.frame.size

            // 判据直接对标窗口当前物理位置与尺寸，杜绝由于外部微调或配置落后导致的跳过复位
            let moved = (abs(curOrigin.x - targetOrigin.x) > 0.5 || abs(curOrigin.y - targetOrigin.y) > 0.5)
            let resized = (abs(curSize.width - targetSize.width) > 0.5 || abs(curSize.height - targetSize.height) > 0.5)
            guard moved || resized else { continue }
            if resized {
                p.setSize(width: CGFloat(nw), height: displayH)
            }
            p.setFrameOrigin(targetOrigin)
        }
        isProgrammaticMove = false
        saveSoon(0.2)
    }

    // MARK: - 全局搜索

    /// 打开全局搜索面板（托盘菜单 / 顶栏按钮 / 全局快捷键三个入口共用）。
    func openGlobalSearch() {
        presentSettingsPanel(
            GlobalSearchView(config: config, onClose: { [weak self] in self?.closeSettings() }),
            on: activeScreen())
    }

    /// 打开搜索结果指向的文件/目录。
    func openSearchHit(_ hit: SearchHit) {
        guard let url = hit.url else { return }
        // 先确认还在（外部可能刚删掉），否则 NSWorkspace 会静默失败，看起来像点了没反应
        guard FileManager.default.fileExists(atPath: url.path) else {
            NSLog("[DeskIsle] 搜索结果已不存在: %@", url.path)
            return
        }
        NSWorkspace.shared.open(url)
    }

    /// 在访达中显示搜索结果指向的文件。
    func revealSearchHit(_ hit: SearchHit) {
        guard let url = hit.url,
              FileManager.default.fileExists(atPath: url.path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// 把某个分区的窗口顶到最前（待办 / 便签类搜索结果的「定位」动作）。
    /// 顺带处理两种「窗口其实看不见」的情况：所在屏处于幽灵隐藏态、分区处于折叠态。
    func focusPartition(_ id: String) {
        guard let panel = panels.first(where: { $0.partitionID == id }) else { return }
        let sid = panel.screen?.displayID ?? 0
        if config.isScreenHidden(sid) { toggleGhost(onScreenID: sid) }
        if config.bool("isCollapsed", of: id) { toggleCollapse(id) }
        panel.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        flashPanel(panel)
    }

    /// 短暂闪烁提醒（alpha 两轮脉动），用于「定位到分区」后的视觉指引。
    /// 用 alpha 而不是移动窗口 —— 不会碰到用户自己摆好的布局。
    func flashPanel(_ panel: NSPanel) {
        let original = panel.alphaValue
        let steps: [(Double, Double)] = [(0.35, 0), (1.0, 0.13), (0.35, 0.26), (1.0, 0.39)]
        for (alpha, delay) in steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak panel] in
                guard let panel else { return }
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.12
                    panel.animator().alphaValue = alpha
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak panel] in
            panel?.alphaValue = original
        }
    }

    // MARK: - 全局快捷键（`settings.globalShortcut`，默认 ⌘⌥D）


    /// 从当前配置重新同步全局快捷键（初次注册或配置热重载时调用）
    func syncHotkeysFromConfig() {
        if let s = config.globalShortcutPersisted, let parsed = Shortcut(persisted: s) {
            currentShortcut = parsed
        } else {
            currentShortcut = .default
        }
        installHotkey(currentShortcut)

        // 搜索快捷键用**另一个热点 ID**，与「显示/隐藏」区分开。
        // 两个键各占一个 id，回调里按 id 分派（见 hotKeyHandler）。
        if let s = config.searchShortcutPersisted, let parsed = Shortcut(persisted: s) {
            searchShortcut = parsed
        } else {
            searchShortcut = .searchDefault
        }
        installSearchHotkey(searchShortcut)
    }

    func registerHotkey() {
        syncHotkeysFromConfig()

        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), hotKeyHandler, 1, &spec, nil, nil)
    }

    @discardableResult
    func installHotkey(_ sc: Shortcut) -> Bool {
        if let old = hotKeyRef { UnregisterEventHotKey(old); hotKeyRef = nil }
        var ref: EventHotKeyRef?
        let st = RegisterEventHotKey(sc.keyCode, sc.carbonMods,
                                     EventHotKeyID(signature: OSType(0x44494B31), id: 1),
                                     GetApplicationEventTarget(), 0, &ref)
        if st == noErr { hotKeyRef = ref; currentShortcut = sc; return true }
        return false
    }

    // MARK: - 搜索快捷键（`settings.searchShortcut`，默认 ⌘⌥F）


    @discardableResult
    func installSearchHotkey(_ sc: Shortcut) -> Bool {
        if let old = searchHotKeyRef { UnregisterEventHotKey(old); searchHotKeyRef = nil }
        var ref: EventHotKeyRef?
        let st = RegisterEventHotKey(sc.keyCode, sc.carbonMods,
                                     EventHotKeyID(signature: OSType(0x44494B31), id: 2),
                                     GetApplicationEventTarget(), 0, &ref)
        if st == noErr { searchHotKeyRef = ref; searchShortcut = sc; return true }
        return false
    }

    /// 设置搜索快捷键：注册失败则回滚旧键并回传错误文案（与主快捷键一致）。
    @discardableResult
    func setSearchShortcut(_ sc: Shortcut) -> (ok: Bool, message: String) {
        let previous = searchShortcut
        if installSearchHotkey(sc) {
            updateSetting("searchShortcut", value: sc.persisted)
            return (true, "已设置为 \(sc.display)")
        }
        _ = installSearchHotkey(previous)
        return (false, "快捷键 \(sc.display) 注册失败（可能被系统或其他应用占用），已保留 \(previous.display)")
    }

    /// 设置新快捷键：注册失败则回滚旧键并回传错误文案（与 Electron 的回滚行为一致）。
    @discardableResult
    func setGlobalShortcut(_ sc: Shortcut) -> (ok: Bool, message: String) {
        let previous = currentShortcut
        if installHotkey(sc) {
            updateSetting("globalShortcut", value: sc.persisted)
            return (true, "已设置为 \(sc.display)")
        }
        _ = installHotkey(previous)
        return (false, "快捷键 \(sc.display) 注册失败（可能被系统或其他应用占用），已保留 \(previous.display)")
    }

}
