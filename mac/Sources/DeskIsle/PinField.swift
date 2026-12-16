import AppKit
import SwiftUI

/// 4 位数字密码输入框。
///
/// 样式与设置面板其它输入框（quietTextField）完全一致：`.plain` 原生字段 +
/// 自绘 `RoundedRectangle(cornerRadius: 6, style: .continuous)` 背景与描边，
/// 焦点时只出现闪烁光标，没有 AppKit 的 focus ring，也没有系统 bezel 的另一套圆角。
///
/// 位数是**原生硬限制**：不用 SwiftUI `TextField` + binding setter 截断（那是软限制 ——
/// 底层 NSTextField 会先显示第 5 位再靠 binding 回写抹掉，快速输入或粘贴时肉眼能看见）。
/// 这里在 NSTextView 的 `shouldChangeTextIn` 直接拒绝「超 4 位 / 非 ASCII 数字」，
/// 从源头保证界面里永远是 ≤4 位数字。
struct PinField: View {
    @Binding var text: String
    let placeholder: String
    var isEnabled: Bool = true
    /// 挂载到窗口后自动聚焦（遮挡层出现 / 重置表单切换时把光标放回输入框）。
    var autoFocus: Bool = false
    /// 字号默认跟表单框（13pt）；遮挡层传 `AppType.gateFont` 与按钮统一到 11pt。
    /// 设置面板的密码框不传，保持表单框口径不动。
    var fontSize: CGFloat = FieldStyle.fontSize
    /// 遮挡层自己画四颗星号，原生字段里的数字必须藏起来，否则会叠在星号上。
    var hidesText: Bool = false
    /// 分区设置的密码框：空位是下划线，输入后换成数字。原生文字同样藏起来。
    var underscores: Bool = false
    var onSubmit: (() -> Void)? = nil

    var body: some View {
        ZStack {
            PinNSView(text: $text, placeholder: underscores ? "" : placeholder,
                      isEnabled: isEnabled, autoFocus: autoFocus,
                      fontSize: fontSize, hidesText: hidesText || underscores,
                      onSubmit: onSubmit)
            if underscores {
                HStack(spacing: 6) {
                    ForEach(0..<4, id: \.self) { i in
                        let glyph = slotGlyph(at: i)
                        Text(glyph)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(i < text.count
                                             ? Color.accentColor
                                             : Color.secondary.opacity(0.35))
                            .frame(width: 14)
                            .offset(y: glyph == "_" ? -3 : 0)
                    }
                }
                .fixedSize()
                .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, FieldStyle.paddingH)
        .padding(.vertical, FieldStyle.paddingV)
        .background(RoundedRectangle(cornerRadius: FieldStyle.cornerRadius, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: FieldStyle.cornerRadius, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
    }

    /// 没输入的位置是下划线，已输入的位置是那一位数字。
    private func slotGlyph(at index: Int) -> String {
        guard index < text.count else { return "_" }
        let i = text.index(text.startIndex, offsetBy: index)
        return String(text[i])
    }
}

/// PinField 的原生字段：无边框、无背景（外层的 SwiftUI 圆角负责观感），
/// 但保留 NSTextField 的编辑/粘贴/426 硬限制行为。
struct PinNSView: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    var isEnabled: Bool = true
    var autoFocus: Bool = false
    var fontSize: CGFloat = FieldStyle.fontSize
    var hidesText: Bool = false
    var onSubmit: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> PinTextField {
        let tf = PinTextField()
        tf.placeholderString = placeholder
        // 表单框默认取 FieldStyle 唯一事实来源；遮挡层通过 fontSize 覆写为 gateFont。
        // 用系统字体而非整字段等宽，避免 placeholder「输入密码」的中文被等宽字撑得难看。
        tf.font = .systemFont(ofSize: fontSize, weight: .regular)
        tf.alignment = .center
        tf.isBordered = false
        tf.bezelStyle = .roundedBezel
        tf.drawsBackground = false
        // 焦点外圈会盖在自绘圆角边框外面，和分区名称输入框的观感不一致；
        // 用户只要闪烁光标定位，所以不要 AppKit 的 focus ring。
        tf.focusRingType = .none
        tf.delegate = context.coordinator
        tf.stringValue = String(text.prefix(4))
        tf.isEnabled = isEnabled
        tf.autoFocus = autoFocus
        tf.hidesText = hidesText
        return tf
    }

    func updateNSView(_ tf: PinTextField, context: Context) {
        context.coordinator.parent = self
        tf.placeholderString = placeholder
        tf.isEnabled = isEnabled
        tf.autoFocus = autoFocus
        tf.hidesText = hidesText
        if tf.stringValue != text { tf.stringValue = text }
        tf.applyHiddenText()
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PinNSView
        init(_ parent: PinNSView) { self.parent = parent }

        func controlTextDidChange(_ obj: Notification) {
            guard let tf = obj.object as? PinTextField else { return }
            parent.text = tf.stringValue
            tf.applyHiddenText()
        }

        func control(_ control: NSControl, textView: NSTextView,
                     doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSText.insertNewline(_:)) {
                parent.onSubmit?()
                return true
            }
            return false
        }
    }
}

/// 4 位数字 NSTextField：位数硬限制在 field editor（NSTextView）层。
///
/// 关键点：`shouldChangeTextIn` 必须实现在 **NSTextField 子类** 上 ——
/// NSTextField 成为第一响应者时，会把自己设为 field editor（一个 NSTextView）的 delegate，
/// 所以 NSTextViewDelegate 的这个方法只会调到 NSTextField 自身，
/// 写在 SwiftUI coordinator（NSTextFieldDelegate）上的同名方法永远不会被调用。
/// 之前的软限制 bug 正是这个原因：界面能敲进第 5 位。
final class PinTextField: NSTextField {
    var autoFocus = false
    /// 为 true 时字段和正在编辑的 field editor 都不画文字，只留点击和按键。
    var hidesText = false {
        didSet { applyHiddenText() }
    }

    func applyHiddenText() {
        let color: NSColor = hidesText ? .clear : .labelColor
        textColor = color
        guard let editor = currentEditor() as? NSTextView else { return }
        editor.textColor = color
        editor.insertionPointColor = hidesText ? .clear : .labelColor
        if hidesText {
            editor.selectedTextAttributes = [.foregroundColor: NSColor.clear]
        }
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        applyHiddenText()
        return ok
    }

    private var focusAttempt = 0
    private var focusRequested = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard autoFocus, window != nil, !focusRequested else { return }
        focusRequested = true
        // 遮挡层出现时分区窗口往往还不是 key（设置密码前焦点在设置面板上，
        // 面板关闭 → 遮挡层挂上，而点击激活窗口是异步的）。若此刻直接
        // makeFirstResponder，非 key 窗口拿不到光标，用户看到的正是
        // 「点进去没有光标闪烁」。与 TodoEditTextField 同口径：分拍轮询
        // 等 isKeyWindow 真正为真再聚焦（最多 8 拍），从分区外点进来也能亮。
        DispatchQueue.main.async { [weak self] in self?.tryFocus() }
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        // 遮挡层已挂着、用户再次点输入框的场景：点击虽会触发分区窗口
        // activatePartition → makeKey，但 NSApp.activate 是异步的，这一次
        // mouseDown 送达时窗口可能仍非 key，AppKit 就不会把光标给它。
        // 轮询兜底：等窗口真正成为 key 再补一次 makeFirstResponder。
        focusAttempt = 0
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
    }
}

extension PinTextField: NSTextViewDelegate {
    /// 非 ASCII 数字、或替换后超过 4 位，一律拒绝（含粘贴 / 输入法）。
    func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange,
                  replacementString: String?) -> Bool {
        let old = textView.string as NSString
        let proposed = old.replacingCharacters(in: affectedCharRange,
                                               with: replacementString ?? "")
        return proposed.count <= 4 && proposed.utf8.allSatisfy { $0 >= 48 && $0 <= 57 }
    }
}
