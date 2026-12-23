import SwiftUI
import AppKit
import DeskIsleCore
import DeskIsleLayout   // Look / DeskFont / PartitionLook：字号与外观三端同源常量

/// 内容是否被密码遮挡。用环境值传给便签编辑器 —— 遮挡态下 NSTextView 的链接 hover
/// toolTip 是 AppKit 层行为，SwiftUI 的 `allowsHitTesting(false)` 拦不住，
/// 光标扫过便签里的 `http://IP` 仍会弹出 URL 提示（等于泄露遮挡内容）。
/// 编辑器读到 true 就清掉 `.link` 属性并禁用光标更新，解除遮挡后恢复。
struct ContentObscuredKey: EnvironmentKey {
    static let defaultValue = false
}
extension EnvironmentValues {
    var contentObscured: Bool {
        get { self[ContentObscuredKey.self] }
        set { self[ContentObscuredKey.self] = newValue }
    }
}

/// 分区标题栏（A）。单独宿主，几何和点击都压在内容与遮挡层之上。
struct PartitionHeaderView: View {
    @ObservedObject var config: Config
    @ObservedObject var passcodeState = PasscodeState.shared
    let id: String

    @State private var isHeaderDropTargeted = false
    @State private var editingTitle = false
    @State private var titleDraft = ""
    @FocusState private var titleFieldFocused: Bool

    private var headerColor: Color { Color(hex: config.styleStr("headerColor", of: id, default: "#38bdf8")) }
    private var locked: Bool { AppDelegate.shared?.isLocked(id) ?? false }
    private var passcodeLocked: Bool { passcodeState.isLocked(id, config: config) }
    private var isCollapsed: Bool { config.bool("isCollapsed", of: id) }
    private var type: String { config.str("type", of: id) ?? "" }

    var body: some View {
        header
            .onDrop(of: [.fileURL], isTargeted: $isHeaderDropTargeted) { providers in
                loadDroppedPaths(providers) { paths in
                    handleHeaderDrop(paths)
                }
                return true
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
                commitTitle()
            }
    }

    // MARK: - 标题栏

    private var defaultTypeIcon: String {
        switch type {
        case "portal": return "📁 "
        case "todo": return "✅ "
        case "notes": return "📝 "
        case "invoice": return "🧾 "
        default: return "📁 "
        }
    }

    /// 从当前标题中分离出 icon 和纯文本名称
    private var titleParts: (icon: String, text: String) {
        let full = config.str("title", of: id) ?? type
        for emoji in ["📁 ", "✅ ", "📝 ", "🧾 ", "📥 ", "📁", "✅", "📝", "🧾", "📥"] {
            if full.hasPrefix(emoji) {
                let rest = String(full.dropFirst(emoji.count)).trimmingCharacters(in: .whitespaces)
                let iconWithSpace = emoji.hasSuffix(" ") ? emoji : emoji + " "
                return (iconWithSpace, rest)
            }
        }
        return (defaultTypeIcon, full)
    }

    private var header: some View {
        // spacing 5（原 6）：标题栏右侧按钮已增至 6 个，
        // 每档省 1pt 就能给中文标题多让出约 8pt —— 正好是一个汉字的三分之一。
        HStack(spacing: 5) {
            if editingTitle {
                HStack(spacing: 4) {
                    Text(titleParts.icon)
                        .font(DeskFont.glyph)
                        .lineLimit(1)
                    TextField("分区名称", text: Binding(
                        get: { titleDraft },
                        set: { titleDraft = String($0.prefix(10)) }
                    ))
                    .textFieldStyle(.plain)
                    .noFocusRing()
                    .font(DeskFont.header)
                    .foregroundStyle(headerColor)
                    .focused($titleFieldFocused)
                    .onSubmit { commitTitle() }
                    .onExitCommand { cancelTitle() }
                    .onChange(of: titleFieldFocused) { f in if !f { commitTitle() } }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.white.opacity(0.16)))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(headerColor.opacity(0.55), lineWidth: 1))
                .frame(width: 172)   // 10 个汉字（12.5pt ≈ 125pt）+ emoji(20pt) + padding(24pt)
                .fixedSize(horizontal: true, vertical: false)
            } else {
                // 单行 + 尾部截断：标题栏高度固定 40pt，一旦换行会把标题栏撑高、
                // 与折叠态（仅 40pt）和 autoFitHeight 的 headerHeight 假设打架。
                Text(config.str("title", of: id) ?? type)
                    .font(DeskFont.header)
                    .foregroundStyle(headerColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { beginTitle() }
            }

            if let badge = config.badgeInfo(of: id) {
                Text(badge.text)
                    .font(DeskFont.badge)
                    .foregroundStyle(badge.hasOverdue ? Color.red : (badge.isAllDone ? Color.green : Color.secondary))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(badge.hasOverdue
                                               ? Color.red.opacity(0.18)
                                               : (badge.isAllDone ? Color.green.opacity(0.18) : Color.primary.opacity(0.10))))
            }

            Color.clear
                .frame(maxWidth: .infinity, maxHeight: PartitionMetrics.headerHeight)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    if AppDelegate.shared?.blockedByLock(id, action: "折叠") != true {
                        AppDelegate.shared?.toggleCollapse(id)
                    }
                }

            // 按钮从左到右：手掌遮挡（仅设密码时）· 锁定 · 置顶 · 折叠 · **设置** · 删除。
            // 「手掌」排最左：它是**内容遮挡的实时状态指示 + 手动遮挡出口** ——
            // 遮挡中橙色高亮、点按保持遮挡；已查看内容则为普通色。与位置锁两套机制，不受其压暗。
            // 「锁定」紧随其后：它是**唯一能在位置锁定态下操作**的按钮（解锁出口），
            // 必须固定在最容易被摸到的位置 —— 否则图标一压暗，用户会找不到怎么解。
            // 「设置」放在删除左侧第一位：**破坏性操作（删除）永远单独待在最右端**，
            // 与它相邻的是入口型按钮而非另一个动作按钮 —— 手顺滑到最右时不会误触删除。
            //
            // 锁定态：除「解锁」外的功能图标一律**压暗 + 提示语换成锁定原因**。
            // 压暗只是「先告诉你点不动」；用户真点了仍会收到一句瞬时提示
            // （拦截在 AppDelegate.blockedByLock）—— 只压暗不给回应会让人以为程序卡住。
            let pinned = config.bool("isAlwaysOnTop", of: id)
            // 手掌遮挡：仅给设了密码的分区显示。与位置锁独立 —— 位置锁定时仍可手动遮挡，
            // 所以不传 dimmed。tint 实时反映遮挡态（与锁定/置顶同一套高亮口径）：
            // 遮挡中 = 橙色高亮，已查看内容 = 普通次要色。点击 = 丢弃本会话解锁态，内容立即重新虚化。
            if passcodeState.isProtected(id, config: config) {
                headerButton("hand.raised.fill",
                             passcodeLocked ? "内容已遮挡（点按保持遮挡）" : "手动遮挡内容",
                             tint: passcodeLocked ? .orange : .secondary) {
                    passcodeState.lock(id: id)
                }
            }
            headerButton(locked ? "lock.fill" : "lock.open",
                         locked ? "解锁该分区" : "锁定该分区",
                         tint: locked ? .orange : .secondary) {
                // 锁定按钮自身**永不压暗**：它是锁定时唯一还有效的出口
                AppDelegate.shared?.togglePartitionLock(id)
            }
            headerButton(pinned ? "pin.fill" : "pin",
                         locked ? lockedTooltip(pinned ? "取消置顶" : "置顶")
                                : (pinned ? "取消置顶" : "置顶"),
                         tint: pinned ? .orange : .secondary, dimmed: locked) {
                AppDelegate.shared?.setPinned(id, !pinned)
            }
            headerButton(isCollapsed ? "chevron.down" : "chevron.up",
                         locked ? lockedTooltip(isCollapsed ? "展开" : "折叠")
                                : (isCollapsed ? "展开分区" : "折叠分区"),
                         dimmed: locked) {
                AppDelegate.shared?.toggleCollapse(id)
            }
            headerButton("gearshape",
                         locked ? lockedTooltip("打开分区设置") : "分区设置",
                         dimmed: locked) {
                AppDelegate.shared?.openPartitionSettings(id)
            }
            // 删除图标用 trash（原为 xmark）—— 与批量操作条的删除图标统一，
            // 「✕」在 macOS 上更多表示「关闭」，而这里是解绑分区，语义要明确。
            headerButton("trash",
                         locked ? lockedTooltip("删除") : "删除分区",
                         dimmed: locked) {
                AppDelegate.shared?.confirmRemovePartition(id)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: PartitionMetrics.headerHeight)   // 固定标题栏高度，内容垂直居中
    }

    // MARK: - 标题行内重命名

    private func beginTitle() {
        // 重命名同样属于「改分区自己」，锁定时在双击这一步就拦下 ——
        // 让用户改完名字再拒绝保存，比一开始就说清楚糟得多。
        if AppDelegate.shared?.blockedByLock(id, action: "重命名") == true { return }
        titleDraft = titleParts.text
        editingTitle = true
        // 视图切换后 TextField 才挂载，焦点需在下一帧设置
        DispatchQueue.main.async { titleFieldFocused = true }
    }

    private func commitTitle() {
        guard editingTitle else { return }
        editingTitle = false
        let t = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = t.isEmpty ? titleParts.text : t
        let newTitle = titleParts.icon + String(body.prefix(10))
        if newTitle != (config.str("title", of: id) ?? "") {
            AppDelegate.shared?.updatePartition(id, key: "title", value: newTitle)
        }
    }

    private func cancelTitle() {
        editingTitle = false
    }

    private func handleHeaderDrop(_ paths: [String]) {
        // 密码遮挡分区不接受拖入 —— 否则可以往看不见的分区里塞文件，绕过遮挡。
        if passcodeLocked {
            Toast.shared.show("分区已遮挡，请先查看内容", detail: "查看后才能放入文件",
                              icon: "hand.raised.fill")
            return
        }
        guard !paths.isEmpty else { return }
        switch type {
        case "portal":
            let dest = config.str("folderPath", of: id) ?? ""
            guard !dest.isEmpty else { return }
            FileDrag.handledInsideApp = true
            let r = AppDelegate.shared?.moveFilesIntoPortal(id, paths: paths, directory: dest)
            if let r = r, r.moved > 0 {
                Toast.shared.show("已移入 \(r.moved) 个文件", icon: "tray.and.arrow.down.fill")
            }
        case "notes":
            let existing = config.str("noteContent", of: id) ?? ""
            let addition = paths.joined(separator: "\n")
            let newText = existing.isEmpty ? addition : existing + "\n" + addition
            AppDelegate.shared?.updateNote(id, newText)
        case "todo":
            for p in paths {
                let name = (p as NSString).lastPathComponent
                AppDelegate.shared?.addTodo(id, text: name)
            }
        case "invoice":
            AppDelegate.shared?.importInvoices(id, paths: paths)
        default:
            break
        }
    }

    /// 标题栏功能按钮。
    ///
    /// `tint` 必须**显式传入**，不能靠调用点在外层链一个 `.foregroundStyle(...)` ——
    /// 内层 Image 上的 `.foregroundStyle(.secondary)` 会盖住外层传下来的环境样式，
    /// 于是「置顶/锁定变橙」这条一直没生效过（图标恒为灰色）。改成参数后一并修好。
    ///
    /// `dimmed`：锁定时压暗到 40%，配合调用点换掉的提示语，
    /// 让人在**点之前**就知道这个按钮现在不会生效。
    private func headerButton(_ icon: String, _ help: String,
                              tint: Color = .secondary,
                              dimmed: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(DeskFont.headerIcon)
                .foregroundStyle(tint)
                .opacity(dimmed ? 0.4 : 1)
                // 固定 14×14：标题栏按钮不能在窄分区里被压缩成 0 宽 —— 那会让「折叠/删除」
                // 变成点不到的隐形按钮，比图标挤在一起更糟。
                .frame(width: 14, height: 14)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(help)
    }

    /// 锁定态下的悬浮提示。与点击后弹出的瞬时提示用同一套措辞，
    /// 免得「悬停看到一套、点了看到另一套」。
    private func lockedTooltip(_ action: String) -> String { "已锁定，无法\(action)" }

}

/// 分区内容（B+C）。背景、圆角和标题栏由外层 AppKit 容器负责，这里只铺内容。
struct PartitionView: View {
    @ObservedObject var config: Config
    /// 分区密码遮挡的会话态（内存态）。单独订阅它，避免污染 config.revision。
    @ObservedObject var passcodeState = PasscodeState.shared
    let id: String

    private var contentTextColor: Color? {
        let s = config.styleStr("textColor", of: id, default: PartitionLook.defaultContentTextColor)
        return s.isEmpty ? nil : Color(hex: s)
    }
    private var passcodeLocked: Bool { passcodeState.isLocked(id, config: config) }
    private var type: String { config.str("type", of: id) ?? "" }

    var body: some View {
        // B+C 一次按宿主给出的高度排完。宿主的框由 PartitionChromeView 钉在 A 之下，
        // 窗口变高只是把这块已经排好的内容多露出来一截。
        VStack(spacing: 0) {
            Rectangle().fill(Color.primary.opacity(0.08))
                .frame(height: PartitionSections.dividerHeight)
            content
                .environment(\.contentObscured, passcodeLocked)
                .blur(radius: passcodeLocked ? 14 : 0)
                .allowsHitTesting(!passcodeLocked)
                .accessibilityHidden(passcodeLocked)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
        .foregroundStyle(contentTextColor ?? Color.primary)
    }

    // MARK: - 内容分发

    @ViewBuilder
    private var content: some View {
        switch type {
        case "portal":
            PortalView(folderPath: config.str("folderPath", of: id) ?? "",
                       viewMode: config.str("viewMode", of: id) ?? "grid",
                       id: id,
                       sortBy: config.str("sortBy", of: id) ?? "name",
                       sortOrder: config.str("sortOrder", of: id) ?? "asc")
        case "notes":
            NotesView(id: id, initialText: config.str("noteContent", of: id) ?? "")
        case "todo":
            TodoView(id: id, config: config)
        case "invoice":
            InvoiceView(id: id, config: config)
        default:
            Text(type)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}


/// 从 drop 进来的 provider 里取出文件路径。
///
/// ⚠️ `loadItem` 是异步的，且**回调不在主线程** —— 所有调用方拿到路径后都要切回主线程再动 UI
/// （这里统一在 `notify` 里切回 `.main`，调用方不必各自记一次）。
///
/// 一个 provider 可能同时给 `Data`（URL 的 dataRepresentation）或 `URL` 两种形态，
/// 两种都要认：不同来源（访达 / 另一个分区 / 浏览器下载）给的不一样。
func loadDroppedPaths(_ providers: [NSItemProvider], completion: @escaping ([String]) -> Void) {
    var paths: [String] = []
    let group = DispatchGroup()
    let lock = NSLock()
    for provider in providers {
        group.enter()
        provider.loadItem(forTypeIdentifier: "public.file-url", options: nil) { item, _ in
            var path: String?
            if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                path = url.path
            } else if let url = item as? URL {
                path = url.path
            }
            if let p = path {
                lock.lock(); paths.append(p); lock.unlock()
            }
            group.leave()
        }
    }
    group.notify(queue: .main) { completion(paths) }
}
