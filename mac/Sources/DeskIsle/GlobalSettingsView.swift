import SwiftUI
import AppKit
import DeskIsleLayout   // PartitionLook：分区外观的默认/值域/模糊档位（三端同口径）
import DeskIsleCore     // PasscodeHash：读取分区密码哈希是否合法

// MARK: - 全局设置

struct GlobalSettingsView: View {
    @ObservedObject var config: Config
    var onClose: (() -> Void)? = nil

    @State private var shortcut: Shortcut = .default
    /// 全局搜索热键（默认 ⌘⌥F）。与「显示 / 隐藏热键」分开录制，互不干扰。
    @State private var searchSc: Shortcut = .searchDefault
    @State private var hint: String?
    @State private var hintOK = true
    /// 「保存布局预设」输入框的内容
    @State private var presetName = ""
    /// 辅助功能授权状态。`AXIsProcessTrusted()` 是一次进程外查询，
    /// 不能在 body 里每次重算 → struct 初始化时取一次，之后靠
    /// `accessibilityTrustChanged` 通知刷新（AppDelegate 在设置面板可见期间轮询 TCC 状态）。
    @State private var axTrusted = AXIsProcessTrusted()

    /// 本屏（光标所在屏 —— 弹窗与托盘菜单都以此为准）的布局预设。
    ///
    /// 依赖 `config.revision` 而不是自己缓存：`config` 是 `@ObservedObject`，
    /// 保存/删除预设都会走 `updateUI` 递增 revision，body 自然重算。
    private var presets: [LayoutPreset] {
        guard let app = AppDelegate.shared else { return [] }
        return app.config.layoutPresets(forScreen: app.activeScreen().displayID)
    }

    private func presetSubtitle(_ p: LayoutPreset) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "MM-dd HH:mm"
        let when = p.savedAt.timeIntervalSince1970 > 0 ? " · \(fmt.string(from: p.savedAt))" : ""
        return "\(p.entries.count) 个分区 · \(alignLabel(p.alignMode))\(when)"
    }

    private func alignLabel(_ mode: String) -> String {
        switch mode {
        case "left": return "左侧纵向"
        case "right": return "右侧纵向"
        default: return "顶部横向"
        }
    }

    /// 申请辅助功能授权：先弹系统授权对话框，再打开对应的系统设置页面。
    ///
    /// ⚠️ 勾选发生在**系统设置进程**里，本应用收不到任何通知，且用户来回一趟往往远超
    /// 一两秒 —— 所以这里**不**做「点完隔 1.5s 复查一次」那种一次性补救（实测抓不到）：
    /// 面板可见期间的轮询和随后的通知都归 AppDelegate 管（见
    /// `beginAccessibilityTrustPolling` / `syncAccessibilityTrust`），
    /// 状态一变就重装监视链并 post `accessibilityTrustChanged`，本行随即翻成「已开启」。
    private func requestAccessibilityTrust() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(opts)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        // 弹窗里当场勾了的话，切回来前状态就已经变了 —— 立刻对齐一次，不等下一拍轮询
        axTrusted = AXIsProcessTrusted()
        AppDelegate.shared?.refreshMouseMonitoring()
    }

    private func savePreset() {
        guard let app = AppDelegate.shared else { return }
        if app.saveLayoutPreset(named: presetName, onScreenID: app.activeScreen().displayID) != nil {
            presetName = ""     // 成功才清空，失败（空名/本屏无分区）保留用户输入便于改
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ModernModalHeader(
                icon: "gearshape.2.fill",
                iconColor: .accentColor,
                title: "全局偏好设置"
            )
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 12)

            Divider().opacity(0.4)

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 14) {
                    // 1. 系统与启动
                    SettingsBlock(title: "系统常驻") {
                        FormRow(icon: "power", iconColor: .blue,
                                title: "开机自动启动") {
                            Toggle("", isOn: Binding(
                                get: { (config.settings["autoStart"] as? Bool) ?? false },
                                set: { AppDelegate.shared?.updateSetting("autoStart", value: $0) }
                            ))
                            .toggleStyle(.switch)
                            .controlSize(.small)
                        }

                        Divider().opacity(0.4).padding(.leading, 54)

                        // 拿到授权 = 光标命中裁决转纯事件驱动，轮询兜底自动关闭（省电 + 响应更快）；
                        // 没拿到 = 退化为自适应轮询（静止 1s / 活动 100ms），功能一致，只是耗电略高。
                        FormRow(icon: "hand.raised.fill", iconColor: axTrusted ? .green : .orange,
                                title: "辅助功能授权",
                                subtitle: axTrusted ? "命中裁决走事件驱动，空闲零轮询"
                                                    : "未授权 → 光标命中改用轮询，耗电略高") {
                            Button(axTrusted ? "已开启" : "去授权") { requestAccessibilityTrust() }
                                .controlSize(.small)
                                .disabled(axTrusted)
                        }
                    }

                // 2. 布局与外观（原名「横排布局与分区宽度」——块内还含默认高度与背景不透明度，
                //    故改用更简洁的统称；三端标题保持一致）
                SettingsBlock(title: "布局与外观") {
                        // 横排最大显示分区数
                        FormRow(icon: "rectangle.split.3x1", iconColor: .cyan,
                                title: "横排显示分区数") {
                            Picker("", selection: Binding(
                                get: { config.maxColumns },
                                set: { AppDelegate.shared?.updateSetting("maxColumns", value: $0) }
                            )) {
                                Text("4 个").tag(4)
                                Text("5 个").tag(5)
                                Text("6 个").tag(6)
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 170)
                        }

                        Divider().opacity(0.4).padding(.leading, 54)

                        // 横排列高方向（只影响「顶部横向排序」）
                        FormRow(icon: "chart.bar.xaxis", iconColor: .teal,
                                title: "横排列高方向") {
                            Picker("", selection: Binding(
                                get: { config.topHeightOrder },
                                set: { AppDelegate.shared?.updateSetting("topHeightOrder", value: $0) }
                            )) {
                                Text("从左到右").tag("leftToRight")
                                Text("从右到左").tag("rightToLeft")
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 170)
                            .help("只影响「顶部横向排序」：\n"
                                  + "从左到右 = 最高的列在最左，向右依次递减或相等；\n"
                                  + "从右到左 = 最高的列在最右，向左依次递减或相等。\n"
                                  + "各列按列高排列，因此列的左右顺序不一定等于分区列表顺序。")
                        }

                        Divider().opacity(0.4).padding(.leading, 54)

                        // 默认与恢复宽度方式
                        FormRow(icon: "arrow.left.and.right", iconColor: .indigo,
                                title: "默认宽度方式") {
                            Picker("", selection: Binding(
                                get: { config.partitionWidthMode },
                                set: { AppDelegate.shared?.updateSetting("partitionWidthMode", value: $0) }
                            )) {
                                Text("自适应均分").tag("auto")
                                Text("固定宽度").tag("custom")
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 150)
                        }

                        ZStack(alignment: .leading) {
                            if config.partitionWidthMode == "auto" {
                                let perScreen = AppDelegate.shared?.perScreenStandardWidths ?? []
                                // 多显示器时每屏宽度不同（宽度是本屏宽度的函数），逐屏列出，
                                // 否则用户只能看到「当前这一块屏」的值，换屏后以为宽度被改了。
                                VStack(alignment: .leading, spacing: 5) {
                                    Text("按每块屏幕的宽度自动计算（间距 16pt，列数 \(config.maxColumns)）：")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                    ForEach(Array(perScreen.enumerated()), id: \.offset) { _, s in
                                        HStack(spacing: 6) {
                                            Text(s.name)
                                                .font(.system(size: 11))
                                            Spacer()
                                            Text("\(Int(s.width)) pt")
                                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                                .foregroundStyle(Color.accentColor)
                                        }
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.04)))
                            } else {
                                HStack(spacing: 8) {
                                    Text("常用宽度备选:")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    ForEach([280, 320, 360, 400], id: \.self) { w in
                                        let isChosen = (Int(config.customPartitionWidth) == w)
                                        Button {
                                            AppDelegate.shared?.updateSetting("partitionWidthMode", value: "custom")
                                            AppDelegate.shared?.updateSetting("customPartitionWidth", value: w)
                                        } label: {
                                            Text("\(w)pt")
                                                .font(.system(size: 10, weight: isChosen ? .semibold : .regular, design: .monospaced))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 3)
                                                .background(
                                                    Capsule().fill(isChosen ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05))
                                                )
                                                .overlay(
                                                    Capsule().strokeBorder(isChosen ? Color.accentColor.opacity(0.6) : Color.clear, lineWidth: 1)
                                                )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.04)))
                            }
                        }
                        .frame(height: 30)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)

                        Divider().opacity(0.4).padding(.leading, 54)

                        // 分区默认高度
                        FormRow(icon: "arrow.up.and.down", iconColor: .teal,
                                title: "分区默认高度") {
                            HStack(spacing: 4) {
                                TextField("高度", value: Binding(
                                    get: { Int(config.defaultPartitionHeight) },
                                    // 与「分区最小高度」同一套夹取（含上限 = 屏幕可用高 - 60），
                                    // 否则填 5000 会出现「最小高度 990 / 默认高度 5000」的自相矛盾
                                    set: { AppDelegate.shared?.setDefaultPartitionHeight($0) }
                                ), formatter: NumberFormatter())
                                .quietTextField()
                                .frame(width: 55)
                                Text("pt")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                        }

                        HStack(spacing: 8) {
                            Text("常用高度备选:")
                                .font(.system(size: 10))
                                .foregroundStyle(.tertiary)
                            ForEach([(140, "140 (下限)"), (160, "160"), (200, "200"), (260, "260")], id: \.0) { h, label in
                                let isChosen = (Int(config.defaultPartitionHeight) == h)
                                Button {
                                    AppDelegate.shared?.setDefaultPartitionHeight(h)
                                } label: {
                                    Text(label)
                                        .font(.system(size: 10, weight: isChosen ? .semibold : .regular))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 3)
                                        .background(
                                            Capsule().fill(isChosen ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05))
                                        )
                                        .overlay(
                                            Capsule().strokeBorder(isChosen ? Color.accentColor.opacity(0.6) : Color.clear, lineWidth: 1)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.bottom, 8)

                        // 分区最小高度
                        FormRow(icon: "arrow.down.to.line", iconColor: .teal,
                                title: "分区最小高度") {
                            HStack(spacing: 4) {
                                TextField("高度", value: Binding(
                                    get: { Int(config.minPartitionHeight) },
                                    set: { AppDelegate.shared?.setMinPartitionHeight($0) }
                                ), formatter: NumberFormatter())
                                .quietTextField()
                                .frame(width: 55)
                                Text("pt")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            .help("新建分区的初始高度与「自适应高度」的下限。\n"
                                  + "未设置时跟随「分区默认高度」。")
                        }

                        HStack(spacing: 8) {
                            Text("常用高度备选:")
                                .font(.system(size: 10))
                                .foregroundStyle(.tertiary)
                            ForEach([(140, "140 (下限)"), (160, "160"), (200, "200"), (260, "260")], id: \.0) { h, label in
                                let isChosen = (Int(config.minPartitionHeight) == h)
                                Button {
                                    AppDelegate.shared?.setMinPartitionHeight(h)
                                } label: {
                                    Text(label)
                                        .font(.system(size: 10, weight: isChosen ? .semibold : .regular))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 3)
                                        .background(
                                            Capsule().fill(isChosen ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05))
                                        )
                                        .overlay(
                                            Capsule().strokeBorder(isChosen ? Color.accentColor.opacity(0.6) : Color.clear, lineWidth: 1)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.bottom, 8)

                        Divider().opacity(0.4).padding(.leading, 54)

                        // 分区背景不透明度（全局，滑动调整）
                        FormRow(icon: "circle.lefthalf.filled", iconColor: .gray,
                                title: "背景不透明度") {
                            HStack(spacing: 8) {
                                Slider(value: Binding(
                                    get: { config.partitionBgOpacity },
                                    set: { AppDelegate.shared?.updateSetting("partitionBgOpacity", value: $0) }
                                ), in: 0...1)
                                .controlSize(.small)
                                .frame(width: 132)
                                Text(String(format: "%.0f%%", config.partitionBgOpacity * 100))
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 40, alignment: .trailing)
                            }
                        }
                    }

                // 3. 交互与快捷键
                SettingsBlock(title: "热键与交互") {
                        FormRow(icon: "command", iconColor: .purple,
                                title: "显隐快捷键") {
                            HStack(spacing: 6) {
                                ShortcutRecorderView(shortcut: $shortcut) { ok, msg in
                                    if ok {
                                        let r = AppDelegate.shared?.setGlobalShortcut(shortcut)
                                        hintOK = r?.ok ?? false
                                        hint = r?.message
                                    } else {
                                        hintOK = false
                                        hint = msg
                                    }
                                }
                                .frame(width: 92, height: 26)

                                Button("默认") {
                                    let r = AppDelegate.shared?.setGlobalShortcut(.default)
                                    shortcut = AppDelegate.shared?.currentShortcut ?? .default
                                    hintOK = r?.ok ?? false
                                    hint = r?.message
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }

                        if let h = hint {
                            HStack {
                                Image(systemName: hintOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                Text(h)
                            }
                            .font(.system(size: 11))
                            .foregroundStyle(hintOK ? Color.green : Color.orange)
                            .padding(.horizontal, 14)
                            .padding(.bottom, 6)
                        }

                        Divider().opacity(0.4).padding(.leading, 54)

                        FormRow(icon: "magnifyingglass", iconColor: .indigo,
                                title: "搜索快捷键") {
                            HStack(spacing: 6) {
                                ShortcutRecorderView(shortcut: $searchSc) { ok, msg in
                                    if ok {
                                        let r = AppDelegate.shared?.setSearchShortcut(searchSc)
                                        hintOK = r?.ok ?? false
                                        hint = r?.message
                                    } else {
                                        hintOK = false
                                        hint = msg
                                    }
                                }
                                .frame(width: 92, height: 26)

                                Button("默认") {
                                    let r = AppDelegate.shared?.setSearchShortcut(.searchDefault)
                                    searchSc = AppDelegate.shared?.searchShortcut ?? .searchDefault
                                    hintOK = r?.ok ?? false
                                    hint = r?.message
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }

                        Divider().opacity(0.4).padding(.leading, 54)

                        FormRow(icon: "magnet", iconColor: .orange,
                                title: "磁吸对齐范围") {
                            Toggle("", isOn: Binding(
                                get: { (config.settings["snapToEdges"] as? Bool) ?? true },
                                set: { AppDelegate.shared?.updateSetting("snapToEdges", value: $0) }
                            ))
                            .toggleStyle(.switch)
                            .controlSize(.small)
                        }

                        Divider().opacity(0.4).padding(.leading, 54)

                        FormRow(icon: "eye", iconColor: .teal,
                                title: "悬停展开预览") {
                            Toggle("", isOn: Binding(
                                get: { (config.settings["hoverPeekCollapsed"] as? Bool) ?? true },
                                set: { AppDelegate.shared?.updateSetting("hoverPeekCollapsed", value: $0) }
                            ))
                            .toggleStyle(.switch)
                            .controlSize(.small)
                        }
                    }

                // 3.5 密码自动锁（全局；每个分区是否设密码仍在分区设置里）
                SettingsBlock(title: "密码自动锁") {
                    FormRow(icon: "lock.rotation", iconColor: .indigo,
                            title: "自动锁定时长") {
                        Picker("", selection: Binding(
                            get: { config.passcodeAutoLockMinutes },
                            set: { AppDelegate.shared?.updateSetting("passcodeAutoLockMinutes", value: $0) }
                        )) {
                            Text("关闭").tag(0)
                            Text("2 分钟").tag(2)
                            Text("3 分钟").tag(3)
                            Text("5 分钟").tag(5)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 220)
                    }
                }

                // 4. 显示器参数
                SettingsBlock(title: "显示器参数 (已连接 \(NSScreen.screens.count) 台)") {
                        ForEach(Array(NSScreen.screens.enumerated()), id: \.offset) { idx, scr in
                            if idx > 0 {
                                Divider().opacity(0.4).padding(.leading, 54)
                            }
                            let isMain = (scr == NSScreen.main)
                            let w = Int(scr.frame.width)
                            let h = Int(scr.frame.height)
                            let scale = scr.backingScaleFactor
                            let name = scr.localizedName.isEmpty ? "显示器 \(idx + 1)" : scr.localizedName
                            FormRow(icon: isMain ? "display.2" : "display",
                                    iconColor: isMain ? .blue : .secondary,
                                    title: name,
                                    subtitle: "\(w) × \(h) pt · \(String(format: "%.1f", scale))x 缩放") {
                                if isMain {
                                    Text("主显示器")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(.blue)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(Color.blue.opacity(0.12)))
                                }
                            }
                        }
                    }

                // 5. 布局预设（按屏保存；应用即把分区搬回记录的位置与尺寸）
                SettingsBlock(title: "布局预设") {
                        FormRow(icon: "rectangle.3.group", iconColor: .purple,
                                title: "保存当前布局") {
                            HStack(spacing: 8) {
                                TextField("预设名称", text: $presetName)
                                    .quietTextField()
                                    .frame(width: 104)
                                    .onSubmit { savePreset() }
                                Button {
                                    savePreset()
                                } label: {
                                    Label("保存", systemImage: "plus")
                                        .font(.system(size: 11))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(presetName.trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                        }

                        if !presets.isEmpty {
                            Divider().opacity(0.4).padding(.leading, 54)
                            ForEach(presets, id: \.key) { p in
                                FormRow(icon: "rectangle.on.rectangle.angled", iconColor: .secondary,
                                        title: p.name,
                                        subtitle: presetSubtitle(p)) {
                                    HStack(spacing: 6) {
                                        Button("应用") {
                                            AppDelegate.shared?.applyLayoutPreset(p)
                                            if let onClose { onClose() }
                                            else { AppDelegate.shared?.closeSettings() }
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)

                                        Button {
                                            AppDelegate.shared?.deleteLayoutPreset(p)
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.system(size: 11))
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                        .help("删除该预设（不影响分区本身）")
                                    }
                                }
                            }
                        }
                    }

                // 6. 配置备份与迁移
                SettingsBlock(title: "数据与备份") {
                        FormRow(icon: "externaldrive.badge.timemachine", iconColor: .green,
                                title: "配置存储") {
                            HStack(spacing: 8) {
                                Button {
                                    AppDelegate.shared?.exportConfigBackup()
                                } label: {
                                    Label("导出配置", systemImage: "square.and.arrow.up")
                                        .font(.system(size: 11))
                                        .frame(minWidth: 78)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                Button {
                                    AppDelegate.shared?.importConfigBackup()
                                } label: {
                                    Label("导入配置", systemImage: "square.and.arrow.down")
                                        .font(.system(size: 11))
                                        .frame(minWidth: 78)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }

                        FormRow(icon: "clock.arrow.circlepath", iconColor: .teal,
                                title: "历史快照") {
                            HStack(spacing: 8) {
                                Text("\(AppDelegate.shared?.config.availableHistory().count ?? 0) 份")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .frame(minWidth: 28, alignment: .trailing)

                                Button {
                                    AppDelegate.shared?.restoreLatestHistory()
                                } label: {
                                    Label("恢复最近一份", systemImage: "arrow.uturn.backward")
                                        .font(.system(size: 11))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            }
            // minHeight: 0 让滚动区在内容很长时让出高度，底栏才能留在面板底部。
            .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)

            Divider().opacity(0.4)

            // 底部固定「完成」。各项改动已经即时写入，这里只负责关掉面板。
            HStack {
                Spacer()
                Button("完成") {
                    if let onClose { onClose() }
                    else { AppDelegate.shared?.closeSettings() }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .frame(width: ModalPanelSize.width, height: ModalPanelSize.height, alignment: .top)
        .noFocusRing()
        .onAppear {
            shortcut = AppDelegate.shared?.currentShortcut ?? .default
            searchSc = AppDelegate.shared?.searchShortcut ?? .searchDefault
            axTrusted = AXIsProcessTrusted()
        }
        // 授权状态（用户在系统设置里勾选 / 取消）由 AppDelegate 在面板可见期间盯着，
        // 一旦变化就重装监视链并 post 这条通知，本行随即从「去授权」翻成「已开启」。
        .onReceive(NotificationCenter.default.publisher(for: .accessibilityTrustChanged)) { _ in
            axTrusted = AXIsProcessTrusted()
        }
    }
}
