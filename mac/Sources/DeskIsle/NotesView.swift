import SwiftUI
import AppKit
import DeskIsleCore
import DeskIsleLayout   // Look / DeskFont / PartitionLook：字号与外观三端同源常量

// MARK: - notes 便签

struct NotesView: View {
    let id: String
    @State private var text: String
    @Environment(\.contentObscured) private var contentObscured
    @State private var isTargeted = false
    /// 鼠标点进便签后就不画占位。空白、且没有点在里面时才出现。
    @State private var cursorInside = false

    init(id: String, initialText: String) {
        self.id = id
        _text = State(initialValue: initialText)
    }

    private var lineCount: Int {
        if text.isEmpty { return 0 }
        return text.split(separator: "\n", omittingEmptySubsequences: false).count
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("\(text.count) 字符 · \(lineCount) 行")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary.opacity(0.8))
                Spacer(minLength: 0)
                if !text.isEmpty {
                    Button {
                        exportNote()
                    } label: {
                        HStack(spacing: 2) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 9))
                            Text("导出")
                                .font(.system(size: 10))
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                    .help("导出为文本文档 (.txt)")
                }
            }
            .padding(.horizontal, 8)
            .frame(height: PartitionMetrics.notesStatusHeight)

            Divider().opacity(0.5)
            Color.clear.frame(height: PartitionMetrics.chromeSecondRowGap)

            ZStack(alignment: .topLeading) {
                if text.isEmpty && !cursorInside {
                    Text("写点什么")
                        .font(.system(size: 13))
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 6)
                        .padding(.top, 0)
                        .allowsHitTesting(false)
                }
                NotesTextEditor(text: $text, onCursorInsideChange: { cursorInside = $0 },
                                linksEnabled: !contentObscured) {
                    AppDelegate.shared?.updateNote(id, text)
                }
            }
            .padding(.horizontal, 2)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(isTargeted ? Color.orange : Color.clear, lineWidth: 2)
            )
        }
        .padding(.bottom, PartitionMetrics.contentInset)
        .contextMenu {
            Button("拷贝全文") {
                copyAll()
            }
            .disabled(text.isEmpty)

            Button("导出为文本文档 (.txt)...") {
                exportNote()
            }
            .disabled(text.isEmpty)

            Divider()

            Button("清空便签", role: .destructive) {
                clearNote()
            }
            .disabled(text.isEmpty)
        }
        // 拖入文件/文件夹 → 把路径追加进便签（与 Electron 一致）
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            appendDroppedPaths(providers)
            return true
        }
    }

    private func copyAll() {
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        Toast.shared.show("已拷贝便签全文", icon: "doc.on.doc")
    }

    private func clearNote() {
        guard !text.isEmpty else { return }
        text = ""
        AppDelegate.shared?.updateNote(id, "")
        Toast.shared.show("已清空便签", icon: "trash")
    }

    private func exportNote() {
        guard !text.isEmpty else { return }
        let panel = NSSavePanel()
        panel.title = "导出便签"
        panel.nameFieldStringValue = "便签.txt"
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
                Toast.shared.show("便签已成功导出", detail: url.lastPathComponent, icon: "doc.text.fill")
            } catch {
                Toast.shared.show("导出失败", detail: error.localizedDescription, icon: "exclamationmark.triangle.fill")
            }
        }
    }

    private func appendDroppedPaths(_ providers: [NSItemProvider]) {
        // 与 collectPaths 同口径：只把路径追加进便签，不搬文件 → 标记为「应用内已接手」。
        FileDrag.handledInsideApp = true
        var paths: [String] = []
        let group = DispatchGroup()
        for provider in providers {
            group.enter()
            provider.loadItem(forTypeIdentifier: "public.file-url", options: nil) { item, _ in
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    paths.append(url.path)
                } else if let url = item as? URL {
                    paths.append(url.path)
                }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            guard !paths.isEmpty else { return }
            let addition = (text.isEmpty ? "" : (text.hasSuffix("\n") ? "" : "\n")) + paths.joined(separator: "\n")
            text += addition
            AppDelegate.shared?.updateNote(id, text)
        }
    }
}

/// 支持 URL 与 IP 智能高亮识别、⌘-单击直达与右键快捷操作的原生便签文本编辑器
private struct NotesTextEditor: NSViewRepresentable {
    @Binding var text: String
    var onCursorInsideChange: (Bool) -> Void
    /// 遮挡态下关掉链接：NSTextView 的链接 hover toolTip 是 AppKit 层行为，
    /// 不清掉 `.link` 属性，光标扫过便签里的 URL 仍会弹出提示（等于泄露遮挡内容）。
    var linksEnabled: Bool = true
    var onCommit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true

        let textView = NotesTextView()
        textView.onCursorInsideChange = onCursorInsideChange
        textView.linksEnabled = linksEnabled
        textView.delegate = context.coordinator
        textView.font = NSFont.systemFont(ofSize: 13)
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = PartitionMetrics.notesLineHeight
        paragraph.maximumLineHeight = PartitionMetrics.notesLineHeight
        paragraph.lineSpacing = 0
        paragraph.paragraphSpacing = 0
        textView.defaultParagraphStyle = paragraph
        textView.typingAttributes = [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph
        ]
        textView.textColor = NSColor.labelColor
        textView.backgroundColor = .clear
        textView.drawsBackground = false
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticLinkDetectionEnabled = true
        textView.isSelectable = true
        textView.isEditable = true
        // 与待办行内编辑的 TextField 同一套系统插入符（颜色和闪烁都交给系统）。
        if #available(macOS 14.0, *) {
            textView.insertionPointColor = .textInsertionPointColor
        }
        textView.textContainerInset = NSSize(width: 4, height: 0)
        textView.autoresizingMask = [.width]
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.textContainer?.widthTracksTextView = true
        textView.linkTextAttributes = [
            .foregroundColor: NSColor.controlAccentColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue
        ]

        scrollView.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.updateText(text)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NotesTextView else { return }
        textView.onCursorInsideChange = onCursorInsideChange
        // 遮挡态切换时同步链接属性：关掉时清掉 .link（toolTip 不再弹），
        // 恢复时重跑 detectLinks（URL/IP 高亮照旧）。
        if textView.linksEnabled != linksEnabled {
            textView.linksEnabled = linksEnabled
            let storage = textView.textStorage
            let full = NSRange(location: 0, length: storage?.length ?? 0)
            if full.length > 0 {
                storage?.beginEditing()
                if linksEnabled {
                    context.coordinator.detectLinks(in: textView)
                } else {
                    storage?.removeAttribute(.link, range: full)
                }
                storage?.endEditing()
            }
        }
        if !context.coordinator.isUpdating && textView.string != text {
            context.coordinator.updateText(text)
        }
    }

    class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NotesTextEditor
        weak var textView: NSTextView?
        var isUpdating = false

        init(_ parent: NotesTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = textView else { return }
            isUpdating = true
            parent.text = tv.string
            parent.onCommit()
            applyLineHeight(in: tv)
            detectLinks(in: tv)
            isUpdating = false
        }

        func updateText(_ newText: String) {
            guard let tv = textView else { return }
            isUpdating = true
            tv.string = newText
            applyLineHeight(in: tv)
            detectLinks(in: tv)
            isUpdating = false
        }

        func applyLineHeight(in tv: NSTextView) {
            guard let storage = tv.textStorage, let paragraph = tv.defaultParagraphStyle else { return }
            let full = NSRange(location: 0, length: storage.length)
            guard full.length > 0 else { return }
            storage.beginEditing()
            storage.addAttribute(.paragraphStyle, value: paragraph, range: full)
            storage.endEditing()
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            if let url = link as? URL {
                NSWorkspace.shared.open(url)
                return true
            } else if let str = link as? String, let url = URL(string: str) {
                NSWorkspace.shared.open(url)
                return true
            }
            return false
        }

        func detectLinks(in tv: NSTextView) {
            guard let storage = tv.textStorage else { return }
            let fullText = storage.string
            let nsString = fullText as NSString
            let fullRange = NSRange(location: 0, length: nsString.length)
            guard fullRange.length > 0 else { return }

            storage.beginEditing()
            storage.removeAttribute(.link, range: fullRange)

            // 1. 系统数据探测器（识别标准 http/https/ftp 链接）
            if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
                let matches = detector.matches(in: fullText, options: [], range: fullRange)
                for match in matches {
                    if let url = match.url {
                        storage.addAttribute(.link, value: url, range: match.range)
                    }
                }
            }

            // 2. 正则探测裸 IPv4 地址与端口（如 192.168.102.193、127.0.0.1:8080）
            let ipPattern = #"\b(?:[0-9]{1,3}\.){3}[0-9]{1,3}(?::[0-9]{1,5})?\b"#
            if let ipRegex = try? NSRegularExpression(pattern: ipPattern) {
                let ipMatches = ipRegex.matches(in: fullText, options: [], range: fullRange)
                for match in ipMatches {
                    var effectiveRange = NSRange()
                    if storage.attribute(.link, at: match.range.location, effectiveRange: &effectiveRange) == nil {
                        let ipStr = nsString.substring(with: match.range)
                        if let url = URL(string: "http://\(ipStr)") {
                            storage.addAttribute(.link, value: url, range: match.range)
                        }
                    }
                }
            }
            storage.endEditing()
        }
    }
}

private final class NotesTextView: NSTextView {
    var onCursorInsideChange: ((Bool) -> Void)?
    /// 遮挡态为 false：禁用自动链接检测，光标扫过便签 URL 不再弹 toolTip。
    var linksEnabled: Bool = true {
        didSet {
            isAutomaticLinkDetectionEnabled = linksEnabled
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        guard let window else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(windowKeyChanged),
                                               name: NSWindow.didBecomeKeyNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(windowKeyChanged),
                                               name: NSWindow.didResignKeyNotification, object: window)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// 刚点下去的时刻。从分区外点进来时 makeKey 会被回滚，紧接着的失焦通知不能把占位文案又画出来。
    private var clickedAt: TimeInterval = 0

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { markClickedIn() }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok {
            clickedAt = 0
            onCursorInsideChange?(false)
        }
        return ok
    }

    override func mouseDown(with event: NSEvent) {
        // 一点击就收起「写点什么」，不等窗口变成 key。
        // 分区是 nonactivatingPanel，从外面点进来时 makeKey 常常被回滚，
        // 插入符要等窗口真正成为 key 才开始闪。
        markClickedIn()
        window?.makeKey()
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
        DispatchQueue.main.async { [weak self] in
            self?.restartCaretBlink()
        }
    }

    @objc private func windowKeyChanged() {
        if window?.isKeyWindow == true, window?.firstResponder === self {
            markClickedIn()
        } else if !justClicked() {
            clickedAt = 0
            onCursorInsideChange?(false)
        }
        restartCaretBlink()
    }

    /// 窗口真正成为 key、且焦点还在便签里时，把插入符的闪烁计时拉起来。
    private func restartCaretBlink() {
        guard window?.isKeyWindow == true, window?.firstResponder === self else { return }
        updateInsertionPointStateAndRestartTimer(true)
    }

    private func markClickedIn() {
        clickedAt = Date.timeIntervalSinceReferenceDate
        onCursorInsideChange?(true)
    }

    private func justClicked() -> Bool {
        clickedAt > 0 && Date.timeIntervalSinceReferenceDate - clickedAt < 0.5
    }

    override func mouseUp(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            let pt = convert(event.locationInWindow, from: nil)
            let idx = characterIndexForInsertion(at: pt)
            if idx < (textStorage?.length ?? 0),
               let link = textStorage?.attribute(.link, at: idx, effectiveRange: nil) {
                let url = (link as? URL) ?? (link as? String).flatMap { URL(string: $0) }
                if let target = url {
                    NSWorkspace.shared.open(target)
                    return
                }
            }
        }
        super.mouseUp(with: event)
    }

    private static let menuTranslations: [String: String] = [
        "Cut": "剪切",
        "Copy": "拷贝",
        "Paste": "粘贴",
        "Paste and Match Style": "粘贴并匹配样式",
        "Delete": "删除",
        "Select All": "全选",
        "Open Link": "在浏览器中打开链接",
        "Open With": "打开方式",
        "Copy Link": "拷贝链接地址",
        "Share...": "共享...",
        "Share": "共享",
        "Font": "字体",
        "Show Fonts": "显示字体",
        "Bold": "粗体",
        "Italic": "斜体",
        "Underline": "下划线",
        "Outline": "轮廓",
        "Styles...": "样式...",
        "Show Colors": "显示颜色",
        "Copy Style": "拷贝样式",
        "Paste Style": "粘贴样式",
        "Bigger": "增大",
        "Smaller": "减小",
        "Kern": "字距",
        "Ligatures": "连字",
        "Baseline": "基线",
        "Use Default": "使用默认",
        "Use None": "不使用",
        "Tighten": "紧缩",
        "Loosen": "稀疏",
        "Use All": "全部使用",
        "Spelling and Grammar": "拼写和语法",
        "Show Spelling and Grammar": "显示拼写和语法",
        "Check Document Now": "立即检查文稿",
        "Check Spelling While Typing": "键入时检查拼写",
        "Check Grammar With Spelling": "检查拼写和语法",
        "Correct Spelling Automatically": "自动纠正拼写",
        "Substitutions": "替换",
        "Show Substitutions": "显示替换",
        "Smart Copy/Paste": "智能拷贝/粘贴",
        "Smart Quotes": "智能引号",
        "Smart Dashes": "智能破折号",
        "Smart Links": "智能链接",
        "Data Detectors": "数据检测器",
        "Text Replacement": "文本替换",
        "Transformations": "转换",
        "Make Upper Case": "大写",
        "Make Lower Case": "小写",
        "Capitalize": "首字母大写",
        "Speech": "语音",
        "Start Speaking": "开始朗读",
        "Stop Speaking": "停止朗读",
        "Layout Orientation": "文字方向",
        "Horizontal": "水平",
        "Vertical": "垂直",
        "AutoFill": "自动填充",
        "AutoFill Contact Info": "自动填充联系人信息",
        "AutoFill Passwords": "自动填充密码",
        "Services": "服务",
        "Quick Look Attachment": "快速查看附件",
        "Look Up": "查询",
        "Search with": "搜索"
    ]

    private static func localizeMenu(_ menu: NSMenu) {
        for item in menu.items {
            let t = item.title.trimmingCharacters(in: .whitespaces)
            if let zh = menuTranslations[t] {
                item.title = zh
            } else if t.hasPrefix("Search with ") {
                let engine = t.dropFirst("Search with ".count)
                item.title = "使用 \(engine) 搜索"
            } else if t.hasPrefix("Look Up ") {
                let term = t.dropFirst("Look Up ".count)
                item.title = "查询 \(term)"
            }
            if let sub = item.submenu {
                localizeMenu(sub)
            }
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let pt = convert(event.locationInWindow, from: nil)
        let idx = characterIndexForInsertion(at: pt)
        let targetLink: URL? = {
            if idx < (textStorage?.length ?? 0),
               let link = textStorage?.attribute(.link, at: idx, effectiveRange: nil) {
                return (link as? URL) ?? (link as? String).flatMap { URL(string: $0) }
            }
            return nil
        }()

        let m = super.menu(for: event) ?? NSMenu()

        // 1. 如果右键落在链接上：剔除系统生成的重复英文项，并在顶部置入原生中文链接动作
        if let target = targetLink {
            m.items.removeAll { item in
                item.title == "Open Link" || item.title == "Copy Link" ||
                item.title == "打开链接" || item.title == "拷贝链接"
            }
            let openItem = NSMenuItem(title: "在浏览器中打开链接", action: #selector(openLinkAction(_:)), keyEquivalent: "")
            openItem.target = self
            openItem.representedObject = target
            m.insertItem(openItem, at: 0)

            let copyItem = NSMenuItem(title: "拷贝链接地址", action: #selector(copyLinkAction(_:)), keyEquivalent: "")
            copyItem.target = self
            copyItem.representedObject = target.absoluteString
            m.insertItem(copyItem, at: 1)

            m.insertItem(NSMenuItem.separator(), at: 2)
        }

        // 2. 注入便签核心功能（拷贝全文、导出、清空便签），紧随基础剪贴操作之后
        if !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let insertIdx: Int = {
                if let pIdx = m.items.firstIndex(where: { $0.action == #selector(NSText.paste(_:)) }) {
                    return pIdx + 1
                }
                return m.items.count
            }()

            let noteItems: [NSMenuItem] = [
                NSMenuItem.separator(),
                NSMenuItem(title: "拷贝全文", action: #selector(copyAllAction(_:)), keyEquivalent: ""),
                NSMenuItem(title: "导出为文本文档 (.txt)...", action: #selector(exportNoteAction(_:)), keyEquivalent: ""),
                NSMenuItem.separator(),
                NSMenuItem(title: "清空便签", action: #selector(clearNoteAction(_:)), keyEquivalent: "")
            ]
            for (offset, item) in noteItems.enumerated() {
                item.target = self
                let dest = min(insertIdx + offset, m.items.count)
                m.insertItem(item, at: dest)
            }
        }

        // 3. 递归汉化所有原生系统菜单项（含 Font/Spelling/Speech/AutoFill 等全部子菜单）
        Self.localizeMenu(m)

        // 4. 去除多余与连续重复的分隔线
        var cleanedItems: [NSMenuItem] = []
        var prevWasSep = true
        for item in m.items {
            if item.isSeparatorItem {
                if !prevWasSep { cleanedItems.append(item) }
                prevWasSep = true
            } else {
                cleanedItems.append(item)
                prevWasSep = false
            }
        }
        if cleanedItems.last?.isSeparatorItem == true {
            cleanedItems.removeLast()
        }
        m.items = cleanedItems

        return m
    }

    @objc private func copyAllAction(_ sender: NSMenuItem) {
        guard !string.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
        Toast.shared.show("已拷贝便签全文", icon: "doc.on.doc")
    }

    @objc private func clearNoteAction(_ sender: NSMenuItem) {
        guard !string.isEmpty else { return }
        string = ""
        didChangeText()
        Toast.shared.show("已清空便签", icon: "trash")
    }

    @objc private func openLinkAction(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func copyLinkAction(_ sender: NSMenuItem) {
        guard let str = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(str, forType: .string)
    }

    @objc private func exportNoteAction(_ sender: NSMenuItem) {
        let textContent = string
        guard !textContent.isEmpty else { return }
        let panel = NSSavePanel()
        panel.title = "导出便签"
        panel.nameFieldStringValue = "便签.txt"
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try textContent.write(to: url, atomically: true, encoding: .utf8)
                Toast.shared.show("便签已成功导出", detail: url.lastPathComponent, icon: "doc.text.fill")
            } catch {
                Toast.shared.show("导出失败", detail: error.localizedDescription, icon: "exclamationmark.triangle.fill")
            }
        }
    }
}
