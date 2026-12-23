import SwiftUI
import AppKit
import DeskIsleLayout   // PartitionLook：分区外观的默认/值域/模糊档位（三端同口径）
import DeskIsleCore     // PasscodeHash：读取分区密码哈希是否合法

// MARK: - 分区级设置

/// 单个分区的设置面板：修改已创建分区的标题 / 映射目录 / 默认视图。
///
/// 补的是三端一致性缺口 —— Electron 版有「分区个性化设置」（可改 `folderPath`），
/// mac 版此前这些只能在**新建时**设定，建好之后无法修改。
struct PartitionSettingsView: View {
    let id: String
    let onSelectFolder: () -> String?
    let onSave: (_ title: String, _ folderPath: String?, _ extensions: [String]?,
                 _ viewMode: String,
                 _ width: Int, _ height: Int, _ style: [String: Any]) -> Void
    let onDelete: () -> Void
    let onClose: () -> Void
    /// 分区密码（隐私遮挡）。点下去就生效，不走底部「完成」的 onSave。
    let onSetPasscode: (_ pin: String) -> Bool
    /// 移除前先在面板里校验当前 PIN：返回 .ok 才真正移除，其余结果（错密码/锁定中）原样回传展示。
    let onVerifyRemovePasscode: (_ pin: String) -> PasscodeState.VerifyResult
    /// 修改密码前仅校验旧 PIN（不移除、不改状态）。与移除共用 verify 的失败计数/递增锁定，
    /// 但「确认修改」提交时才真正调用 —— 这样取消修改不会留下解锁副作用（对齐 Windows）。
    let onVerifyPasscode: (_ pin: String) -> PasscodeState.VerifyResult

    /// ⚠️ 必须留引用的原因：外观里「背景不透明度」的缺省值跟着**全局设置**走
    /// （`settings.partitionBgOpacity`），而全局滑杆可以在面板开着的时候被改；
    /// 面板里的「恢复默认外观」也要读它。这是个 `@ObservedObject` 而非普通 let ——
    /// 用 let 存下来的话，全局值变了面板还在拿旧值写回，会把用户刚调的全局设置顶掉。
    @ObservedObject var config: Config

    @State private var titleText: String
    @State private var folderPath: String
    @State private var viewMode: String
    /// 分区宽高（pt）。面板里的 +/− 与输入框共用这两个值，保存时写回配置并立即改窗口。
    @State private var width: Int
    @State private var height: Int

    // MARK: - 外观（per-partition style）
    //
    // 只有三个颜色键可配，与 `Config.styleKeys` / `PartitionLook` 同名，写入分区的 `style` 字典。
    // 圆角 / 模糊 / 不透明度已在 UI 移除，渲染层统一用固定默认值（见 PartitionView）。
    @State private var bgColor: String
    @State private var headerColor: String
    @State private var textColor: String

    // MARK: - 分区密码（隐私遮挡）
    @State private var hasPasscode: Bool
    @State private var pinDraft: String = ""
    /// 第一次输入的 4 位。输满后界面切到「确认密码」，这时才允许点设置。
    @State private var pinFirst: String = ""
    private enum PinStep { case fresh, confirm }
    @State private var pinStep: PinStep = .fresh
    @State private var pinMessage: String = ""
    /// 移除密码单独一行：只收当前 PIN。
    @State private var removePinDraft: String = ""
    @State private var removePinMessage: String = ""
    /// 修改密码单独一行：当前密码 → 新密码 → 确认密码，都在这一行里换。
    private enum ChangeStep { case current, fresh, confirm }
    @State private var changeStep: ChangeStep = .current
    @State private var changeDraft: String = ""
    @State private var changeFirst: String = ""
    @State private var changeMessage: String = ""
    /// 忘记密码单独一行：先确认本机身份，再在这一行里设新密码。
    /// 系统框的结果是异步回来的，放在类上，避免写进已经过期的 View 副本。
    @StateObject private var forgotGate = ForgotGate()
    @State private var forgotStep: PinStep = .fresh
    @State private var forgotDraft: String = ""
    @State private var forgotFirst: String = ""

    /// 尺寸可调范围。
    /// - 下限：宽 160pt 是「标题 + 两个按钮」还能放下的近似值；高 40pt = 标题栏高度，
    ///   再小就连标题都看不见了（折叠态另走 `isCollapsed`，不走这里）。
    /// - 上限：3000pt 只是防手输天文数字，真正越界的位置由 `ensurePartitionsInBounds` 夹回。
    static let widthRange: ClosedRange<Int> = 160...3000
    static let heightRange: ClosedRange<Int> = 40...3000
    /// 步进档位：宽 20pt / 高 20pt —— 与拖拽边框的手感接近，点几下就能看出差别。
    static let widthStep = 20
    static let heightStep = 20

    private let type: String

    /// 与 `PartitionView.titleParts` 使用**同一份** emoji 表。两处规则必须一致，
    /// 否则会出现「在设置面板改完标题，标题栏的图标丢了」或「图标叠加两次」。
    static let typeEmojis = ["📁 ", "✅ ", "📝 ", "🧾 ", "📥 ", "📁", "✅", "📝", "🧾", "📥"]

    /// 类型元信息（SF Symbol / 名称 / emoji 前缀 / 主题色），与新建面板同源。
    static let typeMeta: [String: (icon: String, label: String, emoji: String, color: Color)] = [
        "portal": ("folder.fill", "映射文件夹", "📁 ", .blue),
        "todo": ("checkmark.circle.fill", "待办清单", "✅ ", .green),
        "notes": ("note.text", "随手便签", "📝 ", .orange),
        "invoice": ("doc.text.fill", "发票归档", "🧾 ", .pink)
    ]

    init(id: String,
         config: Config,
         onSelectFolder: @escaping () -> String?,
         onSave: @escaping (String, String?, [String]?, String, Int, Int, [String: Any]) -> Void,
         onDelete: @escaping () -> Void,
         onClose: @escaping () -> Void,
         onSetPasscode: @escaping (String) -> Bool,
         onVerifyRemovePasscode: @escaping (String) -> PasscodeState.VerifyResult,
         onVerifyPasscode: @escaping (String) -> PasscodeState.VerifyResult) {
        self.id = id
        self.onSelectFolder = onSelectFolder
        self.onSave = onSave
        self.onDelete = onDelete
        self.onClose = onClose
        self.onSetPasscode = onSetPasscode
        self.onVerifyRemovePasscode = onVerifyRemovePasscode
        self.onVerifyPasscode = onVerifyPasscode

        // config 是 `@ObservedObject` 的引用类型属性，必须在尾 closure 之前赋值完。
        self.config = config

        let t = config.str("type", of: id) ?? "portal"
        self.type = t

        // 标题：先剥掉类型 emoji 前缀再放进输入框（保存时补回），
        // 否则会变成「📁 📁 原名称」。
        let full = config.str("title", of: id) ?? ""
        var nameBody = full
        for emoji in Self.typeEmojis where full.hasPrefix(emoji) {
            nameBody = String(full.dropFirst(emoji.count)).trimmingCharacters(in: .whitespaces)
            break
        }

        _titleText = State(initialValue: nameBody)
        _folderPath = State(initialValue: config.str("folderPath", of: id) ?? "")
        _viewMode = State(initialValue: config.str("viewMode", of: id) ?? "grid")

        // 尺寸：配置里存的是 Double，先四舍五入再夹进可调范围。
        // 夹取是必须的 —— 老配置可能缺 width/height（读出来是 0），
        // 面板若显示「宽 0」而用户直接点保存，分区会当场缩成一条线。
        let w = Int(config.num("width", of: id).rounded())
        let h = Int(config.num("height", of: id).rounded())
        _width = State(initialValue: min(max(w > 0 ? w : 200, Self.widthRange.lowerBound),
                                         Self.widthRange.upperBound))
        _height = State(initialValue: min(max(h > 0 ? h : 200, Self.heightRange.lowerBound),
                                          Self.heightRange.upperBound))

        // 外观：缺 key 时 `config.styleStr` 直接返回传入的默认值，必须与渲染端同源（见 `PartitionLook`）。
        _bgColor = State(initialValue: config.styleStr("bgColor", of: id,
                                                       default: PartitionLook.defaultBgColor))
        _headerColor = State(initialValue: config.styleStr("headerColor", of: id,
                                                           default: PartitionLook.defaultHeaderColor))
        _textColor = State(initialValue: config.styleStr("textColor", of: id,
                                                         default: PartitionLook.defaultContentTextColor))

        let storedPasscode = config.str("passcodeHash", of: id) ?? ""
        _hasPasscode = State(initialValue: PasscodeHash.parse(storedPasscode) != nil)
        _forgotGate = StateObject(wrappedValue: ForgotGate())
    }

    // MARK: - 隐私遮挡：设置 / 修改 / 移除（点击即生效，不走 onSave）

    private var changeSubtitle: String {
        switch changeStep {
        case .current: return "当前密码"
        case .fresh: return "新密码"
        case .confirm: return "确认密码"
        }
    }

    private func pinNote(_ text: String) -> some View {
        Text(text)
            .font(.system(size: AppType.meta))
            .foregroundStyle(.red)
            .padding(.leading, 54)
            .padding(.bottom, 8)
    }

    /// 设置面板里的 4 位密码框。说明放在行标题下，框和按钮同一行垂直居中。
    private func pinSlots(_ text: Binding<String>) -> some View {
        PinField(text: text, placeholder: "", underscores: true)
            .frame(width: 108)
    }

    private func resetChange() {
        changeStep = .current
        changeDraft = ""
        changeFirst = ""
        changeMessage = ""
    }

    private func resetForgot() {
        forgotGate.ready = false
        forgotStep = .fresh
        forgotDraft = ""
        forgotFirst = ""
        forgotGate.message = ""
    }

    /// 设置 / 确认修改共用：先做表单校验，再（修改态）校验旧 PIN，最后写新哈希。
    private func commitPasscode() {
        guard pinStep == .confirm else { return }
        guard pinDraft.count == 4, PasscodeHash.isValidPin(pinDraft) else {
            pinMessage = "请输入 4 位数字"; return
        }
        guard pinDraft == pinFirst else {
            pinMessage = "两次输入不一致"
            pinDraft = ""
            return
        }
        guard onSetPasscode(pinDraft) else {
            pinMessage = "设置失败"
            return
        }
        hasPasscode = true
        pinDraft = ""; pinFirst = ""; pinStep = .fresh; pinMessage = ""
        resetChange()
        resetForgot()
        removePinDraft = ""; removePinMessage = ""
    }

    /// 修改密码：当前密码在输满 4 位时立刻校验。通过后这一行改成新密码，再改成确认。
    private func advanceChange(value: String) {
        guard value.count == 4, PasscodeHash.isValidPin(value) else { return }
        switch changeStep {
        case .current:
            switch onVerifyPasscode(value) {
            case .ok, .noPassword:
                changeStep = .fresh
                changeMessage = ""
                DispatchQueue.main.async { changeDraft = "" }
            case .wrongPin:
                changeMessage = "当前密码不对，请重试"
                DispatchQueue.main.async { changeDraft = "" }
            case .locked(let secs):
                changeMessage = "输错太多，\(secs) 秒后再试"
                DispatchQueue.main.async { changeDraft = "" }
            }
        case .fresh:
            changeFirst = value
            changeStep = .confirm
            changeMessage = ""
            DispatchQueue.main.async { changeDraft = "" }
        case .confirm:
            break
        }
    }

    private func commitChange() {
        guard changeStep == .confirm else { return }
        guard changeDraft.count == 4, PasscodeHash.isValidPin(changeDraft) else {
            changeMessage = "请输入 4 位数字"; return
        }
        guard changeDraft == changeFirst else {
            changeMessage = "两次输入不一致"
            changeDraft = ""
            return
        }
        guard onSetPasscode(changeDraft) else {
            changeMessage = "修改失败"
            return
        }
        resetChange()
    }

    private func advanceForgot(value: String) {
        guard forgotGate.ready, value.count == 4, PasscodeHash.isValidPin(value) else { return }
        switch forgotStep {
        case .fresh:
            forgotFirst = value
            forgotStep = .confirm
            forgotGate.message = ""
            DispatchQueue.main.async { forgotDraft = "" }
        case .confirm:
            break
        }
    }

    private func commitForgot() {
        guard forgotStep == .confirm else { return }
        guard forgotDraft.count == 4, PasscodeHash.isValidPin(forgotDraft) else {
            forgotGate.message = "请输入 4 位数字"; return
        }
        guard forgotDraft == forgotFirst else {
            forgotGate.message = "两次输入不一致"
            forgotDraft = ""
            return
        }
        guard onSetPasscode(forgotDraft) else {
            forgotGate.message = "重设失败"
            return
        }
        resetForgot()
    }

    private func beginForgot() {
        let gate = forgotGate
        PasscodeAuth.verifyLocalIdentity(reason: "确认本机身份后重设分区密码") { ok in
            if ok {
                gate.ready = true
                gate.message = ""
            } else {
                gate.ready = false
                gate.message = "未能确认本机身份"
            }
        }
    }

    /// 移除：校验当前 PIN 通过才真正清掉，输错走 verify 的失败计数 / 递增锁定。
    private func verifyRemovePasscode() {
        let result = onVerifyRemovePasscode(removePinDraft)
        switch result {
        case .ok, .noPassword:
            hasPasscode = false
            removePinDraft = ""
            removePinMessage = ""
        case .wrongPin:
            removePinMessage = "密码不对，请重试"
            removePinDraft = ""
        case .locked(let secs):
            removePinMessage = "输错太多，\(secs) 秒后再试"
            removePinDraft = ""
        }
    }

    /// 面板当前值 → 待写入的 `style` 字典。
    ///
    /// 全部等于默认值时返回**空字典**（=「删掉 style，跟随全局」），而不是把默认值写死进配置 ——
    /// 否则以后调整 `PartitionLook` 的默认值时，老分区会被自己当年写死的旧值钉住，永远升不了级。
    private func stylePayload() -> [String: Any] {
        var out: [String: Any] = [:]
        let vBgColor = bgColor.trimmingCharacters(in: .whitespaces)
        if Color(hex: vBgColor) != Color(hex: PartitionLook.defaultBgColor) { out["bgColor"] = vBgColor }
        let vHeader = headerColor.trimmingCharacters(in: .whitespaces)
        if Color(hex: vHeader) != Color(hex: PartitionLook.defaultHeaderColor) { out["headerColor"] = vHeader }
        // 正文色：留空 = 跟随系统。
        let vText = textColor.trimmingCharacters(in: .whitespaces)
        if !vText.isEmpty { out["textColor"] = vText }
        return out
    }

    private var meta: (icon: String, label: String, emoji: String, color: Color) {
        Self.typeMeta[type] ?? ("square", type, "", .gray)
    }
    private var usesFolder: Bool { type == "portal" }
    private var usesViewMode: Bool { type == "portal" }

    /// 分区密码区块里展示的全局自动锁时长（本面板不提供分区级覆盖，避免两套口径打架）。
    private var autoLockLabel: String {
        let m = config.passcodeAutoLockMinutes
        return m == 0 ? "关闭" : "\(m) 分钟"
    }

    /// 宽高调节控件：`−  [数值]  ＋ pt`（标题由外层 `FormRow` 提供，不再自己带 label）。
    /// 中间的数值可直接键入（步进按钮只是快捷方式，不替代输入）；
    /// 越界值统一在保存时夹取 —— 输入中途就强行改写会让「想输 500、刚打完 5 就被弹回」。
    ///
    /// 右端控件宽度与「外观」「密码遮挡」共用 `AppearanceLayout.controlWidth`，
    /// 保证三个卡片里的选项左右端落在同一列。
    private func sizeField(value: Binding<Int>,
                           step: Int, range: ClosedRange<Int>) -> some View {
        HStack(spacing: 6) {
            Button {
                value.wrappedValue = max(range.lowerBound, value.wrappedValue - step)
            } label: {
                Image(systemName: "minus").font(.system(size: 9, weight: .bold))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(value.wrappedValue <= range.lowerBound)
            .help("减小 \(step)pt")

            TextField("", value: value, format: .number)
                .quietTextField()
                .multilineTextAlignment(.center)
                .frame(width: 72)

            Button {
                value.wrappedValue = min(range.upperBound, value.wrappedValue + step)
            } label: {
                Image(systemName: "plus").font(.system(size: 9, weight: .bold))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(value.wrappedValue >= range.upperBound)
            .help("增大 \(step)pt")

            Text("pt")
                .font(.system(size: AppType.meta))
                .foregroundStyle(.tertiary)
        }
        // 右对齐：让 −/数值/＋/pt 的右端与外观块 hex 框、密码块控件的右端落在同一列。
        .frame(width: AppearanceLayout.controlWidth, alignment: .trailing)
    }

    var body: some View {
        // 骨架与全局偏好设置逐项对齐（VStack spacing:0 / header 上下内边距 / 两条分隔线 /
        // 内容 padding(.vertical,14) / footer padding(.vertical,12)）—— 滚动条的宽度与落点
        // 由这套骨架决定，只改 ScrollView 本身不够：少一条分隔线或 spacing 不同，overlay
        // 滚动条就会被挤到面板边缘、右半被裁掉（比全局的细一半）。
        VStack(spacing: 0) {
            ModernModalHeader(icon: meta.icon, iconColor: meta.color, title: "分区设置")
                .padding(.horizontal, 20)
                .padding(.top, 20)
                .padding(.bottom, 12)

            Divider().opacity(0.4)

            // 内容区吃掉标题和底栏之间的高度，底栏才不会跟着内容滚出窗口。
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 14) {
                    // 1. 分区类型（只读：改类型等于重建分区，会丢内容）
                    HStack(spacing: 8) {
                        Image(systemName: meta.icon)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(meta.color)
                        Text(meta.label)
                            .font(.system(size: 12, weight: .medium))
                        Text("类型不可更改")
                            .font(.system(size: AppType.meta))
                            .foregroundStyle(.tertiary)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(meta.color.opacity(0.08)))

                    // 2. 分区名称
                    VStack(alignment: .leading, spacing: 6) {
                        SectionHeader(title: "分区名称（最多 10 字）")
                        HStack(spacing: 8) {
                            if !meta.emoji.isEmpty {
                                Text(meta.emoji.trimmingCharacters(in: .whitespaces))
                                    .font(.system(size: 13))
                            }
                            TextField("分区名称", text: Binding(
                                get: { titleText },
                                set: { titleText = String($0.prefix(10)) }
                            ))
                            .quietTextField()
                        }
                    }

                    // 3. 映射 / 来源目录
                    if type == "invoice" {
                        VStack(alignment: .leading, spacing: 6) {
                            SectionHeader(title: "归档位置")
                            HStack(spacing: 8) {
                                Text(folderPath.isEmpty ? "（尚未建立归档目录）" : folderPath)
                                    .font(.system(size: 11))
                                    .foregroundStyle(folderPath.isEmpty ? Color.orange : Color.secondary)
                                    .lineLimit(2)
                                    .truncationMode(.middle)
                                    .help(folderPath)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Button("选择…") {
                                    if let picked = onSelectFolder() { folderPath = picked }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                Button("打开") {
                                    let path = folderPath.isEmpty
                                        ? (AppDelegate.shared?.ensureInvoiceDirectory(for: id) ?? "")
                                        : folderPath
                                    guard !path.isEmpty else { return }
                                    try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
                                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                    if usesFolder {
                        VStack(alignment: .leading, spacing: 6) {
                            SectionHeader(title: "映射文件夹")
                            HStack(spacing: 8) {
                                Text(folderPath.isEmpty ? "（未设置 — 分区将显示为空）" : folderPath)
                                    .font(.system(size: 11))
                                    .foregroundStyle(folderPath.isEmpty ? Color.orange : Color.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .help(folderPath)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                Button("选择…") {
                                    if let picked = onSelectFolder() { folderPath = picked }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }

                    // 5. 默认视图
                    if usesViewMode {
                        VStack(alignment: .leading, spacing: 6) {
                            SectionHeader(title: "默认视图")
                            Picker("", selection: $viewMode) {
                                Text("网格").tag("grid")
                                Text("列表").tag("list")
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            // 必须钉死为内容区宽度：否则理想宽度 430pt 会把 ScrollView
                            // 撑到 470pt，右侧滚动条被窗口裁掉一半（见 ModalPanelSize.contentWidth）。
                            .frame(width: ModalPanelSize.contentWidth)
                        }
                    }

                    // 6. 宽高设置
                    //
                    // 此前是「SectionHeader + 裸 HStack」，与外观 / 密码遮挡的卡片行两套视觉。
                    // 现在统一为独立块 + FormCard + FormRow（图标 / 标题 / 右侧控件），
                    // 宽、高各占一行，右侧控件宽度与相邻卡片一致。
                    VStack(alignment: .leading, spacing: 6) {
                        SectionHeader(title: "宽高设置")
                        FormCard {
                            FormRow(icon: "arrow.left.and.right", iconColor: .blue,
                                    title: "宽度") {
                                sizeField(value: $width,
                                          step: Self.widthStep, range: Self.widthRange)
                            }
                            Divider().opacity(0.4).padding(.leading, 54)
                            FormRow(icon: "arrow.up.and.down", iconColor: .green,
                                    title: "高度") {
                                sizeField(value: $height,
                                          step: Self.heightStep, range: Self.heightRange)
                            }
                        }
                    }


                    // 6.5 外观（per-partition）
                    //
                    // 只留三个颜色：标题色 / 正文色 / 背景色，外加一键恢复默认。
                    // 圆角值 / 模糊度 / 不透明度三个滑杆已移除 —— 极少调整且容易把分区调乱，
                    // 现在渲染层统一用固定默认值（圆角 16pt、模糊默认档、不透明度跟随全局）。
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeader(title: "外观")
                        FormCard {
                            ColorStyleRow(title: "标题色", value: $headerColor,
                                          fallbackPreview: PartitionLook.defaultHeaderColor)
                            Divider().opacity(0.4).padding(.leading, 54)
                            ColorStyleRow(title: "正文色", value: $textColor,
                                          fallbackPreview: "#ffffff")
                            Divider().opacity(0.4).padding(.leading, 54)
                            ColorStyleRow(title: "背景色", value: $bgColor,
                                          fallbackPreview: PartitionLook.defaultBgColor)
                        }
                        HStack(spacing: 10) {
                            Button("恢复默认外观") {
                                bgColor = PartitionLook.defaultBgColor
                                headerColor = PartitionLook.defaultHeaderColor
                                textColor = PartitionLook.defaultContentTextColor
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }


                    // 6.6 分区密码（隐私遮挡）—— 与「外观」等区块用同一套
                    // SectionHeader + FormCard + FormRow（图标方块 / 标题 / 副标题 / 尾部控件），
                    // 不再是一段裸说明 + 裸输入框。
                    VStack(alignment: .leading, spacing: 6) {
                        SectionHeader(title: "隐私遮挡")
                        FormCard {
                            // 时长是全局口径，这里只展示现值，入口在全局设置里 ——
                            // 分区若各自覆盖一份，空闲判据就会出现两套互相打架的真相。
                            FormRow(icon: "clock", iconColor: .indigo,
                                    title: "自动遮挡") {
                                Text(autoLockLabel)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                            Divider().opacity(0.4).padding(.leading, 54)

                            if !hasPasscode {
                                FormRow(icon: "lock", iconColor: .orange,
                                        title: "输入密码",
                                        subtitle: pinStep == .confirm ? "确认密码" : "新密码") {
                                    HStack(spacing: 6) {
                                        pinSlots($pinDraft)
                                            .onChange(of: pinDraft) { value in
                                                guard pinStep == .fresh,
                                                      value.count == 4,
                                                      PasscodeHash.isValidPin(value) else { return }
                                                pinFirst = value
                                                pinStep = .confirm
                                                pinMessage = ""
                                                DispatchQueue.main.async { pinDraft = "" }
                                            }
                                        Button("设置") { commitPasscode() }
                                            .buttonStyle(.bordered)
                                            .controlSize(.small)
                                            .disabled(pinStep != .confirm)
                                    }
                                }
                                if !pinMessage.isEmpty {
                                    pinNote(pinMessage)
                                }
                            } else {
                                FormRow(icon: "key.fill", iconColor: .orange,
                                        title: "修改密码",
                                        subtitle: changeSubtitle) {
                                    HStack(spacing: 6) {
                                        pinSlots($changeDraft)
                                            .onChange(of: changeDraft) { advanceChange(value: $0) }
                                        Button(changeStep == .confirm ? "确认修改" : "修改") {
                                            commitChange()
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                        .disabled(changeStep != .confirm)
                                        if changeStep != .current {
                                            Button("取消") { resetChange() }
                                                .buttonStyle(.bordered)
                                                .controlSize(.small)
                                        }
                                    }
                                }
                                if !changeMessage.isEmpty { pinNote(changeMessage) }
                                Divider().opacity(0.4).padding(.leading, 54)
                                FormRow(icon: "lock.fill", iconColor: .green,
                                        title: "移除密码",
                                        subtitle: "当前密码") {
                                    HStack(spacing: 6) {
                                        pinSlots($removePinDraft)
                                        Button("移除") { verifyRemovePasscode() }
                                            .buttonStyle(.bordered)
                                            .controlSize(.small)
                                            .disabled(removePinDraft.count != 4)
                                    }
                                }
                                if !removePinMessage.isEmpty { pinNote(removePinMessage) }
                                Divider().opacity(0.4).padding(.leading, 54)
                                FormRow(icon: "questionmark.circle", iconColor: .blue,
                                        title: "忘记密码",
                                        subtitle: forgotGate.ready
                                            ? (forgotStep == .confirm ? "确认密码" : "新密码")
                                            : "确认本机身份") {
                                    HStack(spacing: 6) {
                                        if forgotGate.ready {
                                            pinSlots($forgotDraft)
                                                .onChange(of: forgotDraft) { advanceForgot(value: $0) }
                                            Button("重设") { commitForgot() }
                                                .buttonStyle(.bordered)
                                                .controlSize(.small)
                                                .disabled(forgotStep != .confirm)
                                            Button("取消") { resetForgot() }
                                                .buttonStyle(.bordered)
                                                .controlSize(.small)
                                        } else {
                                            Button("忘记密码") { beginForgot() }
                                                .buttonStyle(.bordered)
                                                .controlSize(.small)
                                        }
                                    }
                                }
                                if !forgotGate.message.isEmpty { pinNote(forgotGate.message) }
                            }
                        }
                    }

                }
                // 关键：钉死内容宽度，否则子视图 430pt 的理想宽度会把 ScrollView
                // 撑到 470pt，右侧滚动条被窗口裁掉一半（见 ModalPanelSize.contentWidth）。
                .frame(width: ModalPanelSize.contentWidth, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }
            .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)

            Divider().opacity(0.4)

            // 底部固定「完成」：名称、文件夹、尺寸、外观在这里一次写回。密码不走这里。
            HStack(spacing: 10) {
                Button(role: .destructive) { onDelete() } label: {
                    Label("删除分区", systemImage: "trash")
                        .font(.system(size: 11))
                }
                .buttonStyle(.bordered)

                Spacer()

                Button("完成") {
                    onSave(titleText.trimmingCharacters(in: .whitespacesAndNewlines),
                           (usesFolder || type == "invoice") ? folderPath : nil,
                           nil,
                           viewMode,
                           min(max(width, Self.widthRange.lowerBound), Self.widthRange.upperBound),
                           min(max(height, Self.heightRange.lowerBound), Self.heightRange.upperBound),
                           stylePayload())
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
        .onExitCommand { onClose() }
    }
}
