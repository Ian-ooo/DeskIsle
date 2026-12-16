import SwiftUI
import AppKit
import DeskIsleLayout   // PartitionLook：分区外观的默认/值域/模糊档位（三端同口径）
import DeskIsleCore     // PasscodeHash：读取分区密码哈希是否合法

// MARK: - 全局搜索

/// 跨分区搜索面板：一次查询覆盖所有映射文件夹 / 待办 / 便签。
struct GlobalSearchView: View {
    @ObservedObject var config: Config
    var onClose: () -> Void

    @State private var query = ""
    @State private var results: [SearchHit] = []
    @State private var selectedIndex: Int = 0
    /// 防抖：边打边搜需要让上一次列举先结束，否则在几千文件的目录上会明显卡手。
    @State private var pending: DispatchWorkItem?
    @FocusState private var fieldFocused: Bool
    @State private var eventMonitor: Any?

    var body: some View {
        VStack(spacing: 0) {
            ModernModalHeader(icon: "magnifyingglass", iconColor: .indigo,
                              title: "全局搜索",
                              subtitle: "映射文件夹 · 待办 · 便签")
                .padding(.horizontal, 20)
                .padding(.top, 20)
                .padding(.bottom, 12)

            // 搜索框
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                TextField("输入文件名、待办或便签内容…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: FieldStyle.fontSize))
                    .focused($fieldFocused)
                    .onSubmit { invokeSelected() }
                if !query.isEmpty {
                    Button {
                        query = ""
                        results = []
                        selectedIndex = 0
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .help("清空")
                }
            }
            .padding(.horizontal, AppType.searchPaddingH)
            .padding(.vertical, AppType.searchPaddingV)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
            .padding(.horizontal, 20)

            Divider().opacity(0.4).padding(.top, 12)

            // 结果
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if query.trimmingCharacters(in: .whitespaces).isEmpty {
                            emptyHint(icon: "text.magnifyingglass",
                                      text: "输入关键词开始搜索")
                        } else if results.isEmpty {
                            emptyHint(icon: "questionmark.folder",
                                      text: "没有匹配的文件、待办或便签")
                        } else {
                            ForEach(Array(results.enumerated()), id: \.element.id) { index, hit in
                                row(hit, index: index)
                                    .id(hit.id)
                                Divider().opacity(0.18).padding(.leading, 46)
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }
                .frame(maxHeight: .infinity)
                .onChange(of: selectedIndex) { newIndex in
                    if newIndex >= 0 && newIndex < results.count {
                        withAnimation(.easeInOut(duration: 0.1)) {
                            proxy.scrollTo(results[newIndex].id, anchor: nil)
                        }
                    }
                }
            }

            Divider().opacity(0.4)

            HStack {
                Text(results.isEmpty ? "—" : "\(results.count) 条结果 · ↑↓ 选择 · 回车打开 · Esc 关闭")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("完成") { onClose() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: ModalPanelSize.width)
        .noFocusRing()
        .onAppear {
            fieldFocused = true
            eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                // 若正在输入法拼音/选词组字，交给输入法处理
                if let textView = NSApp.keyWindow?.firstResponder as? NSTextView,
                   textView.hasMarkedText() {
                    return event
                }
                switch event.keyCode {
                case 126: // Up arrow
                    moveSelection(-1)
                    return nil
                case 125: // Down arrow
                    moveSelection(1)
                    return nil
                case 36:  // Return / Enter
                    if event.modifierFlags.contains(.command) {
                        revealSelected()
                    } else {
                        invokeSelected()
                    }
                    return nil
                case 53:  // Escape
                    onClose()
                    return nil
                default:
                    return event
                }
            }
        }
        .onDisappear {
            if let monitor = eventMonitor {
                NSEvent.removeMonitor(monitor)
                eventMonitor = nil
            }
        }
        .onChange(of: query) { _ in scheduleSearch() }
    }

    // MARK: - 子视图

    private func emptyHint(icon: String, text: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 22))
                .foregroundStyle(.tertiary)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }

    private func row(_ hit: SearchHit, index: Int) -> some View {
        let isSelected = selectedIndex == index
        return HStack(spacing: 10) {
            Image(systemName: hit.kind.icon)
                .font(.system(size: 13))
                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 2) {
                Text(hit.title)
                    .font(.system(size: AppType.rowTitle, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.88))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(hit.detail)
                    .font(.system(size: AppType.meta))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(hit.path ?? hit.detail)
            }

            Spacer(minLength: 8)

            // 文件类：打开 / 在访达中显示；待办与便签：把对应分区顶到前面来
            if hit.path != nil {
                Button("打开") { invokeHit(hit) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button {
                    revealHit(hit)
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 11))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("在访达中显示")
            } else {
                Button("定位分区") { invokeHit(hit) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor.opacity(0.35) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded {
            selectedIndex = index
        })
        .highPriorityGesture(TapGesture(count: 2).onEnded {
            selectedIndex = index
            invokeHit(hit)
        })
    }

    // MARK: - 动作执行

    private func moveSelection(_ delta: Int) {
        guard !results.isEmpty else { return }
        var next = selectedIndex + delta
        if next < 0 { next = results.count - 1 }
        if next >= results.count { next = 0 }
        selectedIndex = next
    }

    private func invokeSelected() {
        guard selectedIndex >= 0 && selectedIndex < results.count else { return }
        invokeHit(results[selectedIndex])
    }

    private func revealSelected() {
        guard selectedIndex >= 0 && selectedIndex < results.count else { return }
        revealHit(results[selectedIndex])
    }

    private func invokeHit(_ hit: SearchHit) {
        if hit.path != nil {
            AppDelegate.shared?.openSearchHit(hit)
        } else {
            AppDelegate.shared?.focusPartition(hit.partitionID)
        }
        onClose()
    }

    private func revealHit(_ hit: SearchHit) {
        if hit.path != nil {
            AppDelegate.shared?.revealSearchHit(hit)
            onClose()
        }
    }

    // MARK: - 搜索调度

    private func scheduleSearch() {
        pending?.cancel()
        let work = DispatchWorkItem { runSearch() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    private func runSearch() {
        pending?.cancel()
        pending = nil
        let q = query
        // 密码遮挡的分区不进索引：先在主线程取 unlocked 快照（ObservedObject 状态属主线程），
        // 再交给后台搜索，避免跨线程读 @Published 状态。
        let state = PasscodeState.shared
        let hidden = Set(config.partitions.compactMap { p -> String? in
            guard let id = p["id"] as? String else { return nil }
            return state.isLocked(id, config: config) ? id : nil
        })
        DispatchQueue.global(qos: .userInitiated).async {
            let hits = GlobalSearch.search(query: q, in: config, hiddenIDs: hidden)
            DispatchQueue.main.async {
                if self.query == q {
                    self.results = hits
                    self.selectedIndex = hits.isEmpty ? -1 : 0
                }
            }
        }
    }
}
