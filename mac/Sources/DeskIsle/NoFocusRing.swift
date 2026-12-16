import AppKit
import SwiftUI

/// 去掉输入框获得焦点时 AppKit 画的那圈蓝色/灰色 focus ring。
///
/// 分区名称输入框用的是 `.textFieldStyle(.plain)` + 自绘圆角背景，看起来干净；
/// 其它输入框（hex 颜色框、宽高数值框、密码框）若沿用系统 roundedBorder，
/// 点进去会在边框外再套一圈选中标识，跟分区名称的观感不一致。
/// 用户要的是「只有闪烁光标定位」，所以这里统一把所有 NSTextField 的
/// `focusRingType` 关掉，边框/背景仍由各自的样式自绘，不受影响。
private final class FocusRingKillerView: NSView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        // SwiftUI 的底层 AppKit 视图不一定在本次调用栈里就位，下一拍再扫一遍窗口。
        DispatchQueue.main.async { [weak window] in
            guard let window, let content = window.contentView else { return }
            Self.disableFocusRings(in: content)
        }
    }

    private static func disableFocusRings(in view: NSView) {
        if let field = view as? NSTextField { field.focusRingType = .none }
        for sub in view.subviews { disableFocusRings(in: sub) }
    }
}

private struct FocusRingKiller: NSViewRepresentable {
    func makeNSView(context: Context) -> FocusRingKillerView { FocusRingKillerView() }
    func updateNSView(_ nsView: FocusRingKillerView, context: Context) {}
}

extension View {
    /// 挂到面板根视图即可：该窗口内所有输入框都不再画焦点外圈，只保留光标。
    func noFocusRing() -> some View { background(FocusRingKiller()) }
}

/// 表单输入框的**唯一字号/内边距事实来源**。
/// 之前 hex 框/数值框/PIN 框各自写 11pt+(6,3)，分区名称框却是 13pt+(8,5)，
/// 同一个设置面板里出现「大而松」和「小而挤」两种观感。这里统一到 13pt+(8,5)，
/// 分区名称框、hex/数值/预设框、PIN 框（含遮挡层）全部引用本组常量。
/// ⚠️ 只作用于显式套 `quietTextField()`/`PinField` 的表单框，不影响便签、
/// 待办行内编辑、全局搜索等紧凑场景（它们有自己的字号体系）。
enum FieldStyle {
    static let fontSize: CGFloat = 13
    static let paddingH: CGFloat = 8
    static let paddingV: CGFloat = 5
    static let cornerRadius: CGFloat = 6
}

/// 与分区名称输入框同款的圆角输入框：`.roundedBorder` 会由 SwiftUI 自己画一圈焦点高亮
/// （`focusRingType = .none` 拦不住），所以改用 `.plain` + 自绘圆角背景/描边，
/// 获得焦点时只出现闪烁光标，四周没有任何选中标识。
/// 字号、内边距、圆角统一取 `FieldStyle`，调用点不要再各自写 `.font(...)`。
private struct QuietTextFieldStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.system(size: FieldStyle.fontSize))
            .padding(.horizontal, FieldStyle.paddingH)
            .padding(.vertical, FieldStyle.paddingV)
            .background(RoundedRectangle(cornerRadius: FieldStyle.cornerRadius, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: FieldStyle.cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
    }
}

extension View {
    func quietTextField() -> some View { modifier(QuietTextFieldStyle()) }
}
