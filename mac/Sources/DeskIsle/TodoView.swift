import SwiftUI
import AppKit
import DeskIsleCore
import DeskIsleLayout   // Look / DeskFont / PartitionLook：字号与外观三端同源常量

// MARK: - todo 待办

struct TodoView: View {
    let id: String
    @ObservedObject var config: Config
    @State private var draft = ""
    @State private var isTargeted = false

    private var todos: [TodoVM] { config.todos(of: id) }
    private var uncompletedTodos: [TodoVM] { todos.filter { !$0.completed } }
    private var completedTodos: [TodoVM] { todos.filter { $0.completed } }
    private var hasCompleted: Bool { !completedTodos.isEmpty }
    private var isCompletedExpanded: Bool {
        config.bool("isCompletedExpanded", of: id)
    }
    private var filterMode: String {
        config.str("todoFilterMode", of: id) ?? "all"
    }

    private var filteredUncompleted: [TodoVM] {
        switch filterMode {
        case "high": return uncompletedTodos.filter { $0.priority == "high" }
        case "today": return uncompletedTodos.filter { TodoDue.isAttention($0.due) }
        default: return uncompletedTodos
        }
    }

    private var filteredCompleted: [TodoVM] {
        switch filterMode {
        case "active", "today": return []
        case "high": return completedTodos.filter { $0.priority == "high" }
        default: return completedTodos
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // 添加待办输入框固定在顶部（所有待办列表之上）
            HStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 10)).foregroundStyle(.tertiary)
                TextField("添加待办，回车确认", text: $draft)
                    .textFieldStyle(.plain)
                    .noFocusRing()
                    .font(.system(size: 12))
                    .onSubmit {
                        AppDelegate.shared?.addTodo(id, text: draft)
                        draft = ""
                    }
                if hasCompleted {
                    Button {
                        AppDelegate.shared?.clearCompletedTodos(id)
                    } label: {
                        Image(systemName: "checkmark.circle.badge.xmark")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("清除已完成待办")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            // 筛选视图（全部 / 未完成 / 高优 / 今天）
            HStack(spacing: 4) {
                todoFilterButton("全部", mode: "all")
                todoFilterButton("未完成", mode: "active")
                todoFilterButton("高优", mode: "high")
                todoFilterButton("今天", mode: "today")
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 4)

            Divider().opacity(0.5)
            if filteredUncompleted.isEmpty && filteredCompleted.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "checklist").font(.system(size: 24)).foregroundStyle(.secondary)
                    Text("暂无待办").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(filteredUncompleted) { TodoRow(partitionId: id, todo: $0) }

                        if !filteredCompleted.isEmpty {
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    let next = !isCompletedExpanded
                                    AppDelegate.shared?.updatePartition(id, key: "isCompletedExpanded", value: next)
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: isCompletedExpanded ? "chevron.down" : "chevron.right")
                                        .font(.system(size: 9, weight: .bold))
                                    Text("已完成 (\(filteredCompleted.count))")
                                        .font(.system(size: 11, weight: .medium))
                                    Spacer()
                                }
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 5)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if isCompletedExpanded {
                                ForEach(filteredCompleted) { TodoRow(partitionId: id, todo: $0) }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .contextMenu {
                    if hasCompleted {
                        Button("清除已完成待办") {
                            AppDelegate.shared?.clearCompletedTodos(id)
                        }
                    }
                }
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            addTodosFromFiles(providers)
            return true
        }
    }

    private func todoFilterButton(_ title: String, mode: String) -> some View {
        Button {
            AppDelegate.shared?.updatePartition(id, key: "todoFilterMode", value: mode)
        } label: {
            Text(title)
                .font(.system(size: 10, weight: filterMode == mode ? .semibold : .regular))
                .foregroundStyle(filterMode == mode ? Color.primary : Color.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(filterMode == mode ? Color.accentColor.opacity(0.18) : Color.clear)
                )
        }
        .buttonStyle(.plain)
    }

    private func addTodosFromFiles(_ providers: [NSItemProvider]) {
        // 与 collectPaths 同口径：只凭文件生成待办，不搬文件 → 标记为「应用内已接手」。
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
            for p in paths {
                let name = (p as NSString).lastPathComponent
                AppDelegate.shared?.addTodo(id, text: "处理: \(name)")
            }
        }
    }
}

/// 把点击位置换成待办文字里的插入点（UTF-16 下标）。点在字的右半边算「这个字后面」。
private enum TodoCaretIndex {
    static func index(in text: String, at point: CGPoint, width: CGFloat) -> Int {
        let ns = text as NSString
        if ns.length == 0 { return 0 }
        let font = NSFont.systemFont(ofSize: 13)
        let storage = NSTextStorage(string: text, attributes: [.font: font])
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: max(width, 1), height: 10_000))
        container.lineFragmentPadding = 0
        container.maximumNumberOfLines = 2
        container.lineBreakMode = .byWordWrapping
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        _ = manager.glyphRange(for: container)
        var fraction: CGFloat = 0
        let idx = manager.characterIndex(
            for: point, in: container, fractionOfDistanceBetweenInsertionPoints: &fraction)
        if idx >= ns.length { return ns.length }
        return fraction > 0.5 ? min(ns.length, idx + 1) : idx
    }
}

private struct TodoRow: View {
    let partitionId: String
    let todo: TodoVM
    @State private var hovering = false
    @State private var isEditing = false
    @State private var editText = ""
    @State private var editCaret = 0
    @State private var isDropTargeted = false
    @State private var textWidth: CGFloat = 0
    @State private var pickingDate = false
    @State private var pickedDate = Date()
    /// 日历刚打开时 DatePicker 会回写一次当前值，这次不要落盘。
    @State private var duePickerReady = false

    private var priorityColor: Color {
        switch todo.priority {
        case "high": return .red
        case "low": return .secondary
        default: return .orange
        }
    }

    private var dueColor: Color {
        if todo.completed { return .secondary }
        switch TodoDue.day(stored: todo.due) {
        case .overdue: return .red
        case .today: return .orange
        default: return .secondary
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Button { AppDelegate.shared?.toggleTodo(partitionId, todo.id) } label: {
                Image(systemName: todo.completed ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundStyle(todo.completed ? Color.green : Color.secondary)
            }
            .buttonStyle(.plain)

            if isEditing {
                // 自管焦点的原生编辑框（NSViewRepresentable）：makeFirstResponder 与
                // 落插入符**同一拍同步完成**，系统聚焦时的整段选中来不及上屏 →
                // 不会再出现「先全选闪一下」。旧的 TextField + FocusState 方案里
                // 聚焦与纠正插入符隔了至少一拍，全选必闪。
                TodoEditField(
                    text: $editText,
                    initialCaret: editCaret,
                    onSubmit: { commitEdit() },
                    onCancel: { cancelEdit() },
                    // 失焦即提交：点别的行、点顶部「添加待办」框等都会先走这里把编辑落盘。
                    // 回车/Esc 结束编辑时 isEditing 已先置 false，守卫保证不重复/误提交。
                    onEndEditing: { if isEditing { commitEdit() } }
                )
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(todo.text)
                    .font(.system(size: 13))
                    .strikethrough(todo.completed)
                    .foregroundStyle(todo.completed ? Color.secondary : Color.primary)
                    .lineLimit(2)
                    .contentShape(Rectangle())
                    .background(GeometryReader { geo in
                        Color.clear
                            .onAppear { textWidth = geo.size.width }
                            .onChange(of: geo.size.width) { textWidth = $0 }
                    })
                    .simultaneousGesture(clickToEdit { point in
                        let width = textWidth > 1 ? textWidth : 10_000
                        startEdit(caretAt: TodoCaretIndex.index(in: todo.text, at: point, width: width))
                    })

                // 文字右侧的空白是这一行的尾部。至少留 16pt，写满时也点得到。
                Spacer(minLength: 16)
                    .contentShape(Rectangle())
                    .simultaneousGesture(clickToEdit { _ in
                        startEdit(caretAt: (todo.text as NSString).length)
                    })
            }

            if let dueLabel = TodoDue.label(stored: todo.due) {
                Button {
                    pickedDate = TodoDue.parse(todo.due) ?? Date()
                    duePickerReady = false
                    pickingDate = true
                } label: {
                    Text(dueLabel)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(dueColor)
                }
                .buttonStyle(.plain)
                .help("到期日，点击修改")
            }

            // 优先级小圆点常驻展示（可直接点击切换优先级）
            Button { AppDelegate.shared?.cycleTodoPriority(partitionId, todo.id) } label: {
                Circle().fill(priorityColor).frame(width: 7, height: 7)
            }
            .buttonStyle(.plain)
            .help("优先级：\(todo.priority)，点击切换")

            if hovering {
                Button { AppDelegate.shared?.removeTodo(partitionId, todo.id) } label: {
                    Image(systemName: "xmark").font(.system(size: 10)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("删除该条")
            }
        }
        .contentShape(Rectangle())
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(isDropTargeted ? Color.accentColor.opacity(0.18) : Color.clear)
        )
        .overlay(
            VStack {
                if isDropTargeted {
                    Rectangle()
                        .fill(Color.accentColor)
                        .frame(height: 2)
                }
                Spacer()
            }
        )
        .onHover { hovering = $0 }
        .popover(isPresented: $pickingDate, arrowEdge: .bottom) {
            DatePicker("到期日", selection: $pickedDate, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .frame(width: 260)
                .padding(8)
                .onChange(of: pickedDate) { value in
                    guard duePickerReady else { return }
                    AppDelegate.shared?.setTodoDue(partitionId, todo.id, due: TodoDue.store(value))
                }
                .onAppear {
                    duePickerReady = false
                    DispatchQueue.main.async { duePickerReady = true }
                }
        }
        .onDisappear {
            // 行在编辑态被移走的兜底提交：勾选完成（未完成→已完成是两个结构位置，
            // SwiftUI 会销毁重建、@State 全丢）、切「高优」筛选、清除已完成、折叠分组、
            // 删除该条等，都会让正在编辑的行离开当前列表。macOS 点 plain 按钮不会让
            // 输入框失焦，所以 onChange(editFocused) 拦不到这些，只能在这里最后提交一次。
            if isEditing { commitEdit() }
        }
        .onDrag {
            NSItemProvider(object: todo.id as NSString)
        }
        .onDrop(of: [.text], isTargeted: $isDropTargeted) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: NSString.self) { item, _ in
                if let sourceId = item as? String {
                    DispatchQueue.main.async {
                        AppDelegate.shared?.moveTodo(partitionId, from: sourceId, to: todo.id)
                    }
                }
            }
            return true
        }
        .contextMenu {
            Button(isEditing ? "完成编辑" : "编辑待办") {
                if isEditing { commitEdit() } else { startEdit(caretAt: (todo.text as NSString).length) }
            }
            Button("切换完成状态") { AppDelegate.shared?.toggleTodo(partitionId, todo.id) }
            Menu("设置日期") {
                Button("今天") { applyDue(Date()) }
                Button("明天") {
                    if let next = Calendar.current.date(byAdding: .day, value: 1, to: Date()) {
                        applyDue(next)
                    }
                }
                Button("选择日期…") {
                    pickedDate = TodoDue.parse(todo.due) ?? Date()
                    duePickerReady = false
                    DispatchQueue.main.async { pickingDate = true }
                }
                if TodoDue.parse(todo.due) != nil {
                    Button("清除日期") { AppDelegate.shared?.setTodoDue(partitionId, todo.id, due: nil) }
                }
            }
            Menu("设置优先级") {
                Button("🔴 高优先级") { AppDelegate.shared?.setTodoPriority(partitionId, todo.id, priority: "high") }
                Button("🟠 中优先级") { AppDelegate.shared?.setTodoPriority(partitionId, todo.id, priority: "medium") }
                Button("⚪ 低优先级") { AppDelegate.shared?.setTodoPriority(partitionId, todo.id, priority: "low") }
            }
            Divider()
            Button("清除已完成待办") { AppDelegate.shared?.clearCompletedTodos(partitionId) }
            Divider()
            Button("删除该条", role: .destructive) { AppDelegate.shared?.removeTodo(partitionId, todo.id) }
        }
    }

    /// 单击（几乎没有位移）才进编辑，拖动仍留给这一行的排序。
    private func clickToEdit(_ action: @escaping (CGPoint) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onEnded { value in
                let dx = value.translation.width
                let dy = value.translation.height
                guard dx * dx + dy * dy < 16 else { return }
                action(value.startLocation)
            }
    }

    private func startEdit(caretAt index: Int) {
        let length = (todo.text as NSString).length
        AppDelegate.shared?.activatePartition(partitionId)
        editText = todo.text
        editCaret = min(max(0, index), length)
        isEditing = true
        // 聚焦由 TodoEditTextField 自己驱动（见 viewDidMoveToWindow → tryFocus），
        // 这里不再 async 设 FocusState —— 那条路聚焦与落插入符隔拍，全选必闪。
    }

    private func commitEdit() {
        let trimmed = editText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && trimmed != todo.text {
            AppDelegate.shared?.setTodoText(partitionId, todo.id, trimmed)
        }
        isEditing = false
    }

    private func cancelEdit() {
        isEditing = false
    }

    private func applyDue(_ date: Date) {
        AppDelegate.shared?.setTodoDue(partitionId, todo.id, due: TodoDue.store(date))
    }
}

/// 待办行内编辑框：包一层原生 NSTextField，自己驱动聚焦。
///
/// 为什么不用 SwiftUI `TextField` + `@FocusState`：程序化聚焦走键盘路径，
/// 系统会先把**整段选中**，插入符纠正在下一拍才到 —— 全选至少闪一帧。
/// 这里 `makeFirstResponder` 与落插入符在**同一拍同步完成**，全选上不了屏。
private struct TodoEditField: NSViewRepresentable {
    @Binding var text: String
    /// 进入编辑时插入符要落的字符位置（点击处）。
    let initialCaret: Int
    var onSubmit: () -> Void
    var onCancel: () -> Void
    /// 失焦（编辑结束）回调；是否提交由调用方结合 isEditing 判断。
    var onEndEditing: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> TodoEditTextField {
        let tf = TodoEditTextField()
        tf.delegate = context.coordinator
        tf.font = .systemFont(ofSize: 13)
        tf.isBordered = false
        tf.isBezeled = false
        tf.drawsBackground = false
        tf.focusRingType = .none
        tf.stringValue = text
        tf.initialCaret = initialCaret
        return tf
    }

    func updateNSView(_ tf: TodoEditTextField, context: Context) {
        context.coordinator.parent = self
        // 编辑中不同步外部文本（会打断插入符/选区）；只在未编辑时跟随绑定。
        if tf.currentEditor() == nil && tf.stringValue != text {
            tf.stringValue = text
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: TodoEditField
        init(_ parent: TodoEditField) { self.parent = parent }

        func controlTextDidChange(_ obj: Notification) {
            guard let tf = obj.object as? NSTextField else { return }
            parent.text = tf.stringValue
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            parent.onEndEditing()
        }

        // 回车提交、Esc 取消 —— 原先走 SwiftUI 的 onSubmit/onExitCommand。
        func control(_ control: NSControl, textView: NSTextView,
                     doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSText.insertNewline(_:)) {
                parent.onSubmit()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                parent.onCancel()
                return true
            }
            return false
        }
    }
}

/// 自管聚焦的 NSTextField：挂上窗口后分拍等分区面板成为 key（从分区外点进来
/// 有一拍延迟），就绪后 makeFirstResponder + 按点击位置落插入符。
private final class TodoEditTextField: NSTextField {
    /// 进入编辑时插入符要落的位置；nil = 末尾。
    var initialCaret: Int?

    private var focusAttempt = 0
    private var focusRequested = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, !focusRequested else { return }
        focusRequested = true
        DispatchQueue.main.async { [weak self] in self?.tryFocus() }
    }

    private func tryFocus() {
        guard let win = window, focusAttempt < 8 else { return }
        guard win.isKeyWindow else {
            focusAttempt += 1
            DispatchQueue.main.async { [weak self] in self?.tryFocus() }
            return
        }
        if win.firstResponder !== currentEditor() {
            win.makeFirstResponder(self)
        }
        guard let editor = currentEditor() as? NSTextView else { return }
        let len = (editor.string as NSString).length
        let idx = min(max(0, initialCaret ?? len), len)
        initialCaret = nil
        placeCaret(at: idx, in: editor)
        // 聚焦后系统偶尔会再整段重选，多压两拍；只在「整段被选中」时才纠正，
        // 不干扰用户刚拖出的正常选区。
        for _ in 0..<2 {
            DispatchQueue.main.async { [weak self] in
                guard let self, let ed = self.currentEditor() as? NSTextView,
                      ed === editor else { return }
                if len > 0 && ed.selectedRange.length == len {
                    self.placeCaret(at: idx, in: ed)
                }
            }
        }
    }

    private func placeCaret(at index: Int, in editor: NSTextView) {
        editor.setSelectedRange(NSRange(location: index, length: 0))
        editor.updateInsertionPointStateAndRestartTimer(true)
    }
}
