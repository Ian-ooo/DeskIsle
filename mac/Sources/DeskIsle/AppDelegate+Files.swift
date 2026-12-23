import AppKit
import ApplicationServices
import Carbon
import SwiftUI
import ServiceManagement
import DeskIsleCore
import DeskIsleLayout

extension AppDelegate {
    // MARK: - 文件操作

    func openFile(_ path: String) {
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    /// **双击条目的统一入口**：按类型分派（进入目录 / 预览图片 / 外部打开）。
    ///
    /// 判据在 `FileKinds.doubleClickAction`（三端同源，有单测钉着）；这里只负责执行。
    /// 三个分支都走过这段代码，portal 各处才不会出现「同一份文件双击行为不同」。
    ///
    /// ⚠️ 图片走**内置预览**而不是 `NSWorkspace.open` —— 后者会把「预览」应用拉到前台，
    /// 用户只是想看一眼，整个前台却被换走了。
    func performDoubleClick(path: String, isDirectory: Bool) {
        switch FileKinds.doubleClickAction(isDirectory: isDirectory, path: path) {
        case .enterDirectory:  openFile(path)          // 网格 / 列表都是扁平视图：进目录 = 在访达打开
        case .previewImage:    QuickPreview.shared.show(path)
        case .openExternally:  openFile(path)
        }
    }

    func revealInFinder(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    /// 在原生终端中打开指定目录或文件所在目录。
    func openInTerminal(_ path: String) {
        let isDir = (try? FileManager.default.attributesOfItem(atPath: path)[.type] as? FileAttributeType) == .typeDirectory
        let targetPath = isDir ? path : (path as NSString).deletingLastPathComponent
        let url = URL(fileURLWithPath: targetPath)
        if let terminalUrl = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
            NSWorkspace.shared.open([url], withApplicationAt: terminalUrl, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    /// 当前系统是否安装了 Visual Studio Code。
    var isVSCodeAvailable: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.VSCode") != nil
    }

    /// 在 VS Code 中打开指定路径。
    func openInVSCode(_ path: String) {
        let url = URL(fileURLWithPath: path)
        guard let vscodeUrl = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.VSCode") else { return }
        NSWorkspace.shared.open([url], withApplicationAt: vscodeUrl, configuration: NSWorkspace.OpenConfiguration())
    }

    func trashFile(_ path: String) {
        _ = trashFileResultingPath(path)
    }

    /// 移到废纸篓，并返回它在废纸篓里的实际路径。
    ///
    /// ⚠️ 不要用 `trashFile` 去实现撤销：系统会给同名文件自动改名（`xxx`、`xxx 2`…），
    /// 只有 `resultingItemURL` 才知道东西最后落在哪个名字上 —— 没有它就还原不回去。
    @discardableResult
    func trashFileResultingPath(_ path: String) -> String? {
        var resulting: NSURL?
        do {
            try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: &resulting)
        } catch {
            NSLog("[DeskIsle] 移入废纸篓失败: %@", error.localizedDescription)
            return nil
        }
        return resulting?.path
    }

    /// 在 portal 分区的当前目录下新建文件夹。
    func createFolderInPortal(_ id: String, path: String, name: String) {
        let fm = FileManager.default
        var safe = name
        for ch in ["/", "\\", ":", "*", "?", "\"", "<", ">", "|"] {
            safe = safe.replacingOccurrences(of: ch, with: "_")
        }
        if safe.isEmpty { safe = "新建文件夹" }
        var full = (path as NSString).appendingPathComponent(safe)
        var i = 2
        while fm.fileExists(atPath: full) {
            full = (path as NSString).appendingPathComponent("\(safe) \(i)")
            i += 1
        }
        do {
            try fm.createDirectory(atPath: full, withIntermediateDirectories: false, attributes: nil)
            FileUndoStack.shared.push(.removeCreated([full]), verb: "新建文件夹")
            NotificationCenter.default.post(name: .portalFolderChanged, object: id)
        } catch {
            NSLog("[DeskIsle] 新建文件夹失败: %@", error.localizedDescription)
        }
    }

    /// 在 portal 分区的当前目录下新建文本文档。
    /// 默认名称 "新建文档.txt"，同名按访达规则自动递增 "新建文档 2.txt"、"新建文档 3.txt"。
    /// 创建成功返回新文件的完整路径。
    @discardableResult
    func createFileInPortal(_ id: String, path: String, baseName: String = "新建文档", ext: String = "txt") -> String? {
        let fm = FileManager.default
        let fileExt = ext.isEmpty ? "" : ".\(ext)"
        var candidate = "\(baseName)\(fileExt)"
        var full = (path as NSString).appendingPathComponent(candidate)
        var i = 2
        while fm.fileExists(atPath: full) {
            candidate = "\(baseName) \(i)\(fileExt)"
            full = (path as NSString).appendingPathComponent(candidate)
            i += 1
        }
        guard fm.createFile(atPath: full, contents: Data(), attributes: nil) else {
            NSLog("[DeskIsle] 新建文本文档失败: %@", full)
            return nil
        }
        FileUndoStack.shared.push(.removeCreated([full]), verb: "新建文本文件")
        NotificationCenter.default.post(name: .portalFolderChanged, object: id)
        return full
    }

    /// 把拖进 portal 分区的文件**移动**到目标目录。
    ///
    /// 三条硬规矩（都是踩过或必然会踩的）：
    /// 1. **绝不覆盖**：同名就按访达习惯自动加「 2」后缀。覆盖是不可撤销的，
    ///    而「多出来一个副本」用户一眼能看见、随手能删。
    /// 2. **不能把文件夹拖进它自己的子孙目录**（`/a` → `/a/b`）：`moveItem` 在部分系统版本上
    ///    会静默产出半截结果，必须显式拒绝。
    @discardableResult
    func moveFilesIntoPortal(_ id: String, paths: [String], directory: String) -> (moved: Int, failed: [String]) {
        let (done, failed, _, pairs) = relocateFiles(paths, into: directory, move: true)
        if done > 0 {
            FileUndoStack.shared.push(.moveBack(pairs: pairs), verb: "移动到此分区")
            NotificationCenter.default.post(name: .portalFolderChanged, object: id)
        }
        return (done, failed)
    }

    // MARK: 同名冲突三选一（移入 / 粘贴共用）

    /// 同名冲突的三种处理：保留两者（自动加「 2」）、停止（整体取消）、替换（覆盖）。
    enum MoveConflictDecision { case keepBoth, stop, replace }

    /// 把一批文件移入 / 贴入 `directory`（move=true 为移动，false 为复制）。
    ///
    /// 遇同名先弹三选一弹窗；「停止」则整体取消（返回 (0, [])）。
    /// 覆盖与 `moveFilesIntoPortal` 完全一致的三条规矩（不覆盖 / 不进子孙 / 同目录 no-op）。
    /// - Returns: `pairs` 是**成功落位的每一对（原路径 → 新路径）** —— ⌘Z 撤销就靠它，
    ///   所以「移成功了多少个」这种粗粒度结果是不够用的。
    func relocateFiles(_ paths: [String], into directory: String, move: Bool)
        -> (done: Int, failed: [String], decision: MoveConflictDecision, pairs: [(from: String, to: String)]) {
        let fm = FileManager.default
        let dir = FileMove.normalize(directory)

        // 1. 冲突检测：只算 shouldMove 为真且目标目录已存在同名的项
        let conflictPaths = FileMove.conflicts(paths, directory: directory) { fm.fileExists(atPath: $0) }
        let decision: MoveConflictDecision
        if conflictPaths.isEmpty {
            decision = .keepBoth
        } else {
            let names = conflictPaths.map { ($0 as NSString).lastPathComponent }
            decision = resolveMoveConflict(names: names)
        }
        guard decision != .stop else { return (0, [], .stop, []) }

        var done = 0
        var failed: [String] = []
        var pairs: [(from: String, to: String)] = []

        for path in paths {
            let name = (path as NSString).lastPathComponent
            // 同目录 / 拖自己进自己 → 跳过（判定口径见 DeskIsleCore/FileMove.swift）
            guard FileMove.shouldMove(path, into: directory) else {
                if FileMove.isSelfOrDescendant(directory, of: path) { failed.append(name) }
                continue
            }

            let target: String
            if decision == .replace {
                // 替换：先删目标再落过去，绝不保留半截
                target = (dir as NSString).appendingPathComponent(name)
                if fm.fileExists(atPath: target) {
                    do { try fm.removeItem(atPath: target) } catch {
                        NSLog("[DeskIsle] 替换前删除失败 %@: %@", target, error.localizedDescription)
                        failed.append(name); continue
                    }
                }
            } else {
                // 保留两者：同名自动加「 2」（与访达一致）
                target = FileMove.destination(for: path, directory: directory) { fm.fileExists(atPath: $0) }
            }

            do {
                if move {
                    try fm.moveItem(atPath: path, toPath: target)
                } else {
                    try fm.copyItem(atPath: path, toPath: target)
                }
                done += 1
                pairs.append((from: path, to: target))
            } catch {
                NSLog("[DeskIsle] 移入分区失败 %@ → %@: %@", path, target, error.localizedDescription)
                failed.append(name)
            }
        }
        return (done, failed, decision, pairs)
    }

    /// 同名冲突弹窗：保留两者 / 停止 / 替换。返回用户的选择；取消（Esc）视为「停止」。
    func resolveMoveConflict(names: [String]) -> MoveConflictDecision {
        let alert = NSAlert()
        alert.messageText = "目标文件夹中已有同名文件"
        let listed = names.prefix(5).map { "• \($0)" }.joined(separator: "\n")
        let more = names.count > 5 ? "\n…等 \(names.count) 个文件" : ""
        alert.informativeText = "以下文件已存在，如何处理？\n\(listed)\(more)"
        alert.alertStyle = .warning
        let keep = alert.addButton(withTitle: "保留两者")
        let stop = alert.addButton(withTitle: "停止")
        let replace = alert.addButton(withTitle: "替换")
        keep.keyEquivalent = "\r"        // 回车 = 保留两者（默认，最不易丢数据）
        stop.keyEquivalent = "\u{1b}"    // Esc = 停止（取消）
        replace.keyEquivalent = ""
        let resp = alert.runModal()
        switch resp {
        case .alertFirstButtonReturn:  return .keepBoth
        case .alertSecondButtonReturn: return .stop
        default:                      return .replace
        }
    }

    /// 重命名文件/文件夹：非法字符消毒 + 同目录重名自动递增（`名称 2`）。
    func renameFile(_ path: String, to newName: String) {
        let fm = FileManager.default
        var safe = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        for ch in ["/", "\\", ":", "*", "?", "\"", "<", ">", "|"] {
            safe = safe.replacingOccurrences(of: ch, with: "_")
        }
        guard !safe.isEmpty else { return }
        let dir = (path as NSString).deletingLastPathComponent
        var target = (dir as NSString).appendingPathComponent(safe)
        // 目标与自身相同时视为 no-op；否则重名递增
        if target != path {
            let ext = (safe as NSString).pathExtension
            let base = (safe as NSString).deletingPathExtension
            var i = 2
            while fm.fileExists(atPath: target) {
                let numbered = ext.isEmpty ? "\(base) \(i)" : "\(base) \(i).\(ext)"
                target = (dir as NSString).appendingPathComponent(numbered)
                i += 1
            }
        }
        let oldName = (path as NSString).lastPathComponent
        do {
            try fm.moveItem(atPath: path, toPath: target)
            if target != path {
                FileUndoStack.shared.push(.rename(path: target, oldName: oldName), verb: "重命名")
            }
        } catch {
            NSLog("[DeskIsle] 重命名失败: %@", error.localizedDescription)
        }
    }

    // MARK: - portal 当前浏览目录（内存态，不落盘）




    /// PortalView 上报当前浏览路径（传根目录或空串 = 清除记录）。
    func setPortalBrowsePath(_ id: String, _ path: String) {
        let norm = normalizePath(path)
        if norm.isEmpty || norm == normalizePath(browseRootPath(id)) {
            portalBrowsePaths.removeValue(forKey: id)
        } else {
            portalBrowsePaths[id] = norm
        }
    }

    func normalizePath(_ p: String) -> String {
        guard !p.isEmpty else { return "" }
        return (p as NSString).standardizingPath
    }

    /// 分区的内容根目录：portal = `folderPath`。
    func browseRootPath(_ id: String) -> String {
        return config.str("folderPath", of: id) ?? ""
    }

    /// 内容度量（自适应高度）应采用的目录：正在浏览子文件夹时用子文件夹，否则用根目录。
    /// 记录失效（目录被删 / 映射路径被改 / 已不在根目录之下）时自动回退根目录。
    func effectiveBrowsePath(_ id: String) -> String {
        let root = browseRootPath(id)
        guard let sub = portalBrowsePaths[id], !sub.isEmpty else { return root }
        let rootNorm = normalizePath(root)
        guard !rootNorm.isEmpty, sub != rootNorm,
              sub.hasPrefix(rootNorm.hasSuffix("/") ? rootNorm : rootNorm + "/"),
              FileManager.default.fileExists(atPath: sub)
        else { return root }
        return sub
    }

    /// 自适应内容高度：**只改高度，宽度保持当前值**。
    /// 「自适应宽高」功能（标题栏按钮 / 双击右下角 / 批量宽高菜单）已整体移除 ——
    /// 外接多显示器下按屏重算标准宽度会和用户手动拖好的宽度打架，故不再提供任何重置宽度的入口。
    /// 仅保留双击右边缘的 `resetPartitionWidth`（语义独立、只重置宽度不改高度）。
    ///
    /// ⚠️ 对 portal 必须按 `effectiveBrowsePath`（当前浏览目录）而不是配置里的根目录计数，
    /// 否则进入子文件夹后点自适应，会用最外层的条目数来设置高度。
    /// - parameter expandIfCollapsed: 折叠中的分区是否**顺势展开**。
    ///   只有「用户显式点自适应」的入口才传 true（双击底边）——
    ///   他想看内容，展开是符合预期的；而隐式触发（切网格⇄列表后重算、设置面板保存、
    ///   「所有分区自适应高度」批量）必须保持折叠，否则批量一次会把所有折叠分区全展开。
    func autoFitHeight(_ id: String, expandIfCollapsed: Bool = false) {
        // 双保险：双击底边的入口已在 PartitionPanel.sendEvent 里按锁提前 return，
        // 这里再拦一次是为了挡住托盘菜单与「全部批量自适应」等其余入口。
        if blockedByLock(id, action: "自适应高度") { return }
        guard let panel = panels.first(where: { $0.partitionID == id }) else { return }
        let screen = panel.screen ?? referenceScreen()
        // 宽度不参与自适应；内容高度计算（便签折行 / 网格列数）用当前宽度即可。
        let targetW = CGFloat(config.num("width", of: id))
        let type = config.str("type", of: id) ?? ""

        // 内容高度口径全部集中在 PartitionMetrics（与视图侧的 padding / 行高一一对应）
        var contentH: CGFloat = 120
        switch type {
        case "notes":
            contentH = PartitionMetrics.notesContentHeight(
                text: config.str("noteContent", of: id) ?? "", width: targetW)
        case "todo":
            let todos = config.todos(of: id)
            let mode = config.str("todoFilterMode", of: id) ?? "all"
            let isExpanded = config.bool("isCompletedExpanded", of: id)

            let uncTodos: [TodoVM]
            let compTodos: [TodoVM]
            switch mode {
            case "active":
                uncTodos = todos.filter { !$0.completed }
                compTodos = []
            case "completed":
                uncTodos = []
                compTodos = todos.filter { $0.completed }
            default:
                uncTodos = todos.filter { !$0.completed }
                compTodos = todos.filter { $0.completed }
            }

            // ⚠️ 判定折行必须用**实测字宽**（半角 7.2 / 全角 12.9），不能用「字符数 ÷ 13」：
            // 13 只对中文碰巧成立，英文/数字实际只有 7.2，每行容量被低估约 1.8 倍，
            // 于是没折行的英文待办会被误判成折行，每条多算 16pt。口径收在 PartitionMetrics。
            let multilineCount = PartitionMetrics.todoMultilineCount(
                texts: uncTodos.map { $0.text }, width: targetW)

            if mode == "completed" {
                contentH = PartitionMetrics.todoContentHeight(count: compTodos.count)
            } else {
                contentH = PartitionMetrics.todoContentHeight(
                    uncompletedCount: uncTodos.count,
                    completedCount: compTodos.count,
                    isCompletedCollapsed: !isExpanded,
                    multilineCount: multilineCount
                )
            }
        case "invoice":
            let filter = config.str("invoiceFilter", of: id) ?? "all"
            let visible = InvoiceCatalog.visible(
                config.invoices(of: id),
                filter: filter,
                query: "",
                sortBy: config.str("invoiceSortBy", of: id) ?? "date",
                order: config.str("invoiceSortOrder", of: id) ?? "desc"
            )
            if filter == "all" {
                let reimbursed = visible.filter { InvoiceCatalog.isReimbursed($0) }.count
                contentH = PartitionMetrics.invoiceContentHeight(
                    unreimbursedCount: visible.count - reimbursed,
                    reimbursedCount: reimbursed,
                    isReimbursedCollapsed: !config.bool("isReimbursedExpanded", of: id)
                )
            } else {
                contentH = PartitionMetrics.invoiceContentHeight(count: visible.count)
            }
        case "portal":
            let path = effectiveBrowsePath(id)   // 子文件夹浏览中 → 用当前目录，而不是根目录
            let n = portalEntryCount(path)
            // ⚠️ 列表视图「一行一条」、网格视图「按 tile 宽换行」，两种布局的行数差好几倍 ——
            // 一律按网格算，会让列表视图下的自适应高度严重偏离（内容被裁或空出一大截）。
            let isList = (config.str("viewMode", of: id) ?? "grid") == "list"
            contentH = isList ? PartitionMetrics.listContentHeight(count: n)
                              : PartitionMetrics.gridContentHeight(count: n, width: targetW)
        default:
            contentH = 120
        }

        // 夹取口径走 `PartitionMetrics.windowHeight` —— 不再在这里手抄一遍。
        // ⚠️ 这里曾自己写 `min(max(header + contentH, minHeight), visibleFrame.height - 60)`，
        // 与 `windowHeight` 差一个 `max(minHeight, …)`，于是**单测覆盖的是另一条分支**
        // （测的是 `windowHeight`，跑的是这行手抄版）。同一口径只能有一处实现。
        //
        // ⚠️ 但 `windowHeight` 的 `visibleScreenHeight - 60` 上限是个老启发式：
        // 只预留 60pt 边距、且隐含「可视区顶 = 物理顶」。真实边距是
        // 「导航栏下沿（visualTopMargin，主屏 100）+ Dock 上沿留 16」，主屏上
        // 还有菜单栏把可视区顶压下来 25pt —— 不复核的话，撑满上限的分区
        // 底部会捅进 Dock（实测 Dock 上沿 1140、窗底 1155）。这里按物理口径复核，
        // 用户显式设置的最小高度仍然优先（与 windowHeight 的 `max(min, cap)` 一致）。
        let minH = effectiveMinPartitionHeight(on: screen)
        let band = visibleBand(on: screen)
        let fitCap = band.bottom - visualTopMargin(for: screen) - 16
        let h = min(PartitionMetrics.windowHeight(contentHeight: contentH,
                                                  visibleScreenHeight: screen.visibleFrame.height,
                                                  minimumHeight: minH),
                    max(minH, fitCap))

        // ⚠️ 折叠态默认**保持折叠**：此前这里无条件写 `isCollapsed = false`，
        // 于是跑一次「所有分区自适应高度」会把所有折叠中的分区一次性全部展开 ——
        // 折叠本来就是为了省地方。保持折叠时只更新「存储的展开高度」（下次展开即生效），
        // 屏幕上的窗口仍保持标题栏高度（40）；只有显式入口才顺势展开。
        let wasCollapsed = config.bool("isCollapsed", of: id)
        let collapsed = wasCollapsed && !expandIfCollapsed
        // 夹取位置要按**实际显示高度**算，折叠时用 40，否则会把折叠分区无谓地上移
        let displayH = collapsed ? PartitionMetrics.headerHeight : h

        // 越过屏幕右边缘时左移 x
        let curX = CGFloat(config.num("x", of: id))
        let maxX = screen.frame.width - targetW - 16
        let finalX = max(16, min(curX, maxX))

        // 越过屏幕底部时上移 y。
        // ⚠️ 钳制必须与写入/落窗同一口径（物理顶部原点）：这里以前直接拿
        // `visibleFrame.height` 当纵向总高（= 假设 y 从可视区顶起算），与
        // `nativeOrigin` 差一个菜单栏高度 —— 主屏上自适应高度撑满时窗口顶
        // 会被顶到菜单栏/导航栏之上（换缩放分辨率后实测必现）。
        // （band 已在上方按高度上限复核时算出）
        //
        // ⚠️ 只有**显示高度真的变了**才夹 y。此前不管高度有没有变都夹一遍，
        // 于是「2 条待办、内容高度低于最小高度 ⇒ 算出来还是 200」时，双击底边
        // 高度纹丝不动、整窗却被夹上去（实测 y 790 → 774）——用户看到的就是
        // 「点自适应反而上移」。越界纠正的职责在 align / 拖动落位，不在这里。
        let curY = CGFloat(config.num("y", of: id))
        let currentDisplayH: CGFloat = wasCollapsed
            ? PartitionMetrics.headerHeight
            : CGFloat(config.num("height", of: id))
        let finalY = CGFloat(LayoutEngine.adaptiveY(
            currentY: Double(curY),
            currentDisplayHeight: Double(currentDisplayH),
            newDisplayHeight: Double(displayH),
            top: Double(band.top),
            visibleBottom: Double(band.bottom)))

        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == id }) else { return }
            parts[i]["height"] = Int(h.rounded())
            parts[i]["x"] = Int(finalX.rounded())
            parts[i]["y"] = Int(finalY.rounded())
            if wasCollapsed && expandIfCollapsed { parts[i]["isCollapsed"] = false }
            raw["partitions"] = parts
        }

        let o = nativeOrigin(screen, x: finalX, y: finalY, h: displayH)
        // ⚠️ 必须走 applyFramePreservingIntent：PartitionPanel.constrainFrameRect 会拒绝
        // 「非本意」的尺寸变更 —— 直接 setFrame 时新高度被丢弃、origin 却照新高度算好的
        // finalY 落下去，表现就是「高度没变、整窗上移」。
        panel.applyFramePreservingIntent(
            NSRect(x: o.x, y: o.y, width: targetW, height: displayH))
        refreshHitTest()
        saveSoon(0.2)
    }

    /// 初始化分区宽度（双击分区右边）：回到**当前宽度模式对应的标准宽度**，保持高度不变。
    ///
    /// ⚠️⚠️ 文档曾写「重置为初始宽度（280）」，那**只对固定宽度模式成立**，实际行为按模式分叉：
    /// - `custom`（固定宽度）→ `Config.customPartitionWidth`，默认 280
    /// - `auto`（自动宽度）→ `standardPartitionWidth(for: screen)`，**按该分区所在屏幕的宽度均分**
    ///   （1920 屏得到 364，而非 280）
    ///
    /// ⇒ 用户把宽度设成固定 400 之后双击右边，看到的**不是 400** 而是按模式算出的标准宽度。
    /// 这是既定行为（与「自适应」保持同一口径），此处只把文档校准，别当成 bug 顺手改掉。
    func resetPartitionWidth(_ id: String) {
        guard let panel = panels.first(where: { $0.partitionID == id }) else { return }
        // 用配置归属屏，不用瞬时 panel.screen：插拔时 AppKit 可能把窗口暂时挂到外接屏。
        let screen = homeScreen(forPartition: id) ?? panel.screen ?? referenceScreen()
        let targetW = standardPartitionWidth(for: screen)
        let isCollapsed = config.bool("isCollapsed", of: id)
        let h = CGFloat(config.num("height", of: id))
        let displayH = isCollapsed ? PartitionMetrics.headerHeight : h

        // 越过屏幕右边缘时左移 x
        let curX = CGFloat(config.num("x", of: id))
        let maxX = screen.frame.width - targetW - 16
        let finalX = max(16, min(curX, maxX))
        let curY = CGFloat(config.num("y", of: id))

        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == id }) else { return }
            parts[i]["width"] = Int(targetW.rounded())
            parts[i]["x"] = Int(finalX.rounded())
            // 双击右边回到标准列宽 → 解除「手动固定」标记
            parts[i].removeValue(forKey: "isCustomWidth")
            raw["partitions"] = parts
        }

        let o = nativeOrigin(screen, x: finalX, y: curY, h: displayH)
        // 同上：改宽度也是本意尺寸变更，必须开 allowFrameSizeChange，否则宽度会被打回。
        panel.applyFramePreservingIntent(
            NSRect(x: o.x, y: o.y, width: targetW, height: displayH))
        refreshHitTest()
        saveSoon(0.2)
    }

    func portalEntryCount(_ path: String) -> Int {
        // 口径与 PortalView 的网格、标题栏徽标**同一份**（DirectoryScan）。
        // 这里手动写第二遍过滤规则，就是「网格 10 项、徽标 11」那类不一致的源头。
        DirectoryScan.visibleCount(in: path)
    }

    /// 「所有分区自适应高度」：只作用于**指定显示器**上的分区（默认 = 光标所在屏）。
    /// 多显示器下每屏独立，其他屏的分区保持原样；只调高度，宽度一律不动。
    func autoFitAll(onScreenID sid: CGDirectDisplayID? = nil) {
        let scr = resolvedScreen(sid)
        let ids = partitionIDs(on: scr)
        let skipped = lockedOnes(ids)
        for id in ids where !isLocked(id) { autoFitHeight(id) }
        noteSkippedLocked(skipped.count, action: "自适应高度")
    }

    // MARK: - 待办增删改

    func addTodo(_ pid: String, text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == pid }) else { return }
            var todos = parts[i]["todos"] as? [[String: Any]] ?? []
            todos.append(["id": UUID().uuidString, "text": t, "completed": false, "priority": "medium"])
            parts[i]["todos"] = todos
            raw["partitions"] = parts
        }
        saveSoon(0.2)
    }

    func removeTodo(_ pid: String, _ tid: String) {
        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == pid }),
                  var todos = parts[i]["todos"] as? [[String: Any]] else { return }
            todos.removeAll { ($0["id"] as? String) == tid }
            parts[i]["todos"] = todos
            raw["partitions"] = parts
        }
        saveSoon(0.2)
    }

    func setTodoText(_ pid: String, _ tid: String, _ text: String) {
        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == pid }),
                  var todos = parts[i]["todos"] as? [[String: Any]] else { return }
            for j in 0..<todos.count where (todos[j]["id"] as? String) == tid { todos[j]["text"] = text }
            parts[i]["todos"] = todos
            raw["partitions"] = parts
        }
        saveSoon(0.4)
    }

    func cycleTodoPriority(_ pid: String, _ tid: String) {
        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == pid }),
                  var todos = parts[i]["todos"] as? [[String: Any]] else { return }
            let order = ["high", "medium", "low"]
            for j in 0..<todos.count where (todos[j]["id"] as? String) == tid {
                let cur = (todos[j]["priority"] as? String) ?? "medium"
                let idx = order.firstIndex(of: cur) ?? 1
                todos[j]["priority"] = order[(idx + 1) % order.count]
            }
            parts[i]["todos"] = todos
            raw["partitions"] = parts
        }
        saveSoon(0.2)
    }

    /// `due` 为 `yyyy-MM-dd`，传 nil 或空串则去掉日期。非法字符串同样去掉，避免脏数据留在配置里。
    func setTodoDue(_ pid: String, _ tid: String, due: String?) {
        let stored: String?
        if let due, TodoDue.parse(due) != nil {
            stored = due
        } else {
            stored = nil
        }
        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == pid }),
                  var todos = parts[i]["todos"] as? [[String: Any]] else { return }
            for j in 0..<todos.count where (todos[j]["id"] as? String) == tid {
                if let stored {
                    todos[j]["due"] = stored
                } else {
                    todos[j].removeValue(forKey: "due")
                }
            }
            parts[i]["todos"] = todos
            raw["partitions"] = parts
        }
        saveSoon(0.2)
    }

    func setTodoPriority(_ pid: String, _ tid: String, priority: String) {
        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == pid }),
                  var todos = parts[i]["todos"] as? [[String: Any]] else { return }
            for j in 0..<todos.count where (todos[j]["id"] as? String) == tid {
                todos[j]["priority"] = priority
            }
            parts[i]["todos"] = todos
            raw["partitions"] = parts
        }
        saveSoon(0.2)
    }

    func clearCompletedTodos(_ pid: String) {
        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == pid }),
                  var todos = parts[i]["todos"] as? [[String: Any]] else { return }
            todos.removeAll { ($0["completed"] as? Bool) == true }
            parts[i]["todos"] = todos
            raw["partitions"] = parts
        }
        saveSoon(0.2)
    }

    /// 待办事项拖拽重排序：把 sourceId 移动到 targetId 的位置
    func moveTodo(_ pid: String, from sourceId: String, to targetId: String) {
        guard sourceId != targetId else { return }
        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == pid }),
                  var todos = parts[i]["todos"] as? [[String: Any]] else { return }
            guard let fromIdx = todos.firstIndex(where: { ($0["id"] as? String) == sourceId }),
                  let toIdx = todos.firstIndex(where: { ($0["id"] as? String) == targetId }) else { return }
            let item = todos.remove(at: fromIdx)
            todos.insert(item, at: toIdx)
            parts[i]["todos"] = todos
            raw["partitions"] = parts
        }
        saveSoon(0.2)
    }

    // MARK: - 内容探测（portal 自动刷新）
    //
    // 全应用只跑**一个**定时器（FolderWatcher，2s 节拍）。
    // 历史上这里是各分区各自轮询，分区越多定时器越多，已合并到一处。


    /// 重建探测目标。portal 提供映射目录（另有 30s 低频指纹层，见 FolderWatcher）。
    func startFolderWatching() {
        folderWatcher.isActive = { [weak self] id in
            self?.isPartitionWorthWatching(id) ?? false
        }
        folderWatcher.onChange = { [weak self] id in
            // 不在这里清徽标缓存。清掉之后 body 会在主线程把目录再列一遍，
            // 紧接着 `load()` 的后台扫描又列一次。新数字由扫描结束时写回。
            NotificationCenter.default.post(name: .portalFolderChanged, object: id)
        }
        // 事件相关性判据要的是「当前正在显示哪个目录」——现取，所以进出子目录
        // 不需要重建监听（重建会白跑一遍指纹）。
        folderWatcher.displayedPath = { [weak self] id in
            self?.effectiveBrowsePath(id) ?? ""
        }
        folderWatcher.update(partitions: config.partitions) { [weak self] id, type in
            guard let self = self else { return "" }
            return self.config.str("folderPath", of: id) ?? ""
        }
        folderWatcher.start()
    }

    /// 列表扫完后，用这次的可见条目数更新标题栏徽标。
    ///
    /// 数字变了才会重画。没变只续上缓存时间，避免下次 body 因为 TTL 到期又去列目录。
    func storePortalBadge(_ id: String, count: Int) {
        config.storeBadgeCount(id, count)
    }

    /// 该分区当前是否值得做内容探测。
    /// 已折叠（内容不显示）、所在屏处于隐藏态（幽灵模式）的分区一律跳过 —— 省电。
    func isPartitionWorthWatching(_ id: String) -> Bool {
        guard let p = config.partition(id) else { return false }
        if Config.bool(p["isCollapsed"]) { return false }
        if let sid = p["screenId"] as? Int, config.isScreenHidden(CGDirectDisplayID(sid)) {
            return false
        }
        return true
    }

    func stopFolderWatching() {
        folderWatcher.stop()
    }
}
