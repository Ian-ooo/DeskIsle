import SwiftUI
import DeskIsleCore

/// 内容区上的密码遮挡层：半透明底 + 居中的 4 位 PIN 输入框。
///
/// 只盖内容区，标题栏不受影响 —— 分区仍可从标题栏拖动（项目铁律：分区只能从标题栏拖）。
/// 状态由 `PasscodeState.shared` 驱动：验证成功后 `isLocked` 变 false，本层自动消失。
///
/// 文案刻意不出现「解锁」二字：标题栏最左侧的「锁定 / 解锁该分区」是**位置锁**，
/// 与本层的**内容遮挡**是两套独立机制。两者共用一个词会让用户以为输入 PIN 是在解锁位置。
/// 因此这里只说「查看内容」。改密码不在遮挡层做，只留在分区设置的「修改密码」。
struct PasscodeGate: View {
    let id: String
    private let fieldWidth: CGFloat = 180

    @ObservedObject private var state = PasscodeState.shared
    @State private var pin = ""
    @State private var message = ""
    @State private var now = Date()
    /// 眼睛打开时，已输入的那几位显示数字；关掉则全部是星号。
    @State private var pinRevealed = false

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var remaining: Int { state.lockedSeconds(id) }
    private var canSubmit: Bool { pin.count == 4 && remaining <= 0 }

    var body: some View {
        VStack(spacing: 10) {
            // 顶部提示：图标 + 文案同行，对齐 Windows 端「输入密码查看内容」。
            // 「4 位」不再写进文案——下方 4 颗圆点已经表达了位数，重复反而啰嗦。
            // 图标沿用 mac 端手势语义（位置锁用锁、内容遮挡用手掌），不做成锁形，
            // 避免和标题栏那个「锁定该分区」的位置锁混为一谈。
            HStack(spacing: 6) {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("输入密码查看内容")
                    .font(.system(size: AppType.gateFont))
                    .foregroundStyle(.secondary)
            }

            // 框内固定四颗星：没输入是灰色，每输入一位点亮一位。
            // 原生字段仍接收按键，但文字藏起来，避免数字叠在星号上。
            // 右侧眼睛只切换「已输入的那几位」是数字还是星号。
            ZStack {
                PinField(text: $pin, placeholder: "",
                         isEnabled: remaining <= 0, autoFocus: true,
                         fontSize: AppType.gateFont, hidesText: true,
                         onSubmit: submit)
                    .frame(width: fieldWidth)
                // fixedSize：否则 HStack 会被拉成整框宽，四颗星贴在左边。
                // 按自身宽度摆好后，由 ZStack 放到输入框正中。眼睛不占这行的位置。
                HStack(spacing: 8) {
                    ForEach(0..<4, id: \.self) { i in
                        Text(starText(at: i))
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(i < pin.count
                                             ? Color.accentColor
                                             : Color.secondary.opacity(0.35))
                            .frame(width: 16)
                            // 「*」墨水偏上，下移 4pt。下划线贴着基线，上移 3pt，避免沉到框底。数字不移。
                            .offset(y: glyphShift(starText(at: i)))
                    }
                }
                .fixedSize()
                .allowsHitTesting(false)
                HStack {
                    Spacer()
                    Button {
                        pinRevealed.toggle()
                    } label: {
                        // 图标表示当前状态，不表示点击后的动作：藏着是划掉的眼睛，明文是睁开的眼睛并加亮。
                        Image(systemName: pinRevealed ? "eye" : "eye.slash")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(pinRevealed ? Color.accentColor : Color.secondary)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusable(false)
                    .help(pinRevealed ? "隐藏密码" : "显示密码")
                    .padding(.trailing, 4)
                }
            }
            .frame(width: fieldWidth)

            if remaining > 0 {
                Text("输错太多，\(remaining) 秒后再试")
                    .font(.system(size: AppType.gateFont))
                    .foregroundStyle(.orange)
            } else if !message.isEmpty {
                Text(message)
                    .font(.system(size: AppType.gateFont))
                    .foregroundStyle(.red)
            }

            // 改密码不放在遮挡层，只留在分区设置的「修改密码」。
            GateButton(title: "查看内容", style: .primary, enabled: canSubmit) {
                submit()
            }
        }
        // 公用口径：遮挡层只覆盖 B+C（由 PartitionView 把本层挂在整个 B+C 容器上），
        // 卡片在其内部**顶部对齐 + 固定留白**，且留白是全局常量、不读该分区的高度。
        // 旧写法按各自 revealHeight 把卡片居中，两个不同高度的随手便签顶边就对不齐；
        // 更早的写法撑满可用高度后由 VStack 默认居中，高度动画期间还会逐帧滑移
        // （大分区实测约 145pt）。现在两者都不可能发生。
        .padding(.top, PartitionSections.gateTopInset)
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // 遮盖层顶部必须贴着标题栏下沿走直角：`.background(.ultraThinMaterial)`
        // 不带 in: 时材质视图会套系统默认圆角，在标题栏下方形成一道内凹弧线，
        // 看起来像一张卡片浮在里面而不是把内容整块盖住。显式 Rectangle 让遮盖
        // 层自身四角都是直角；窗口外围（左右/底部）的圆角仍由 PartitionView 的
        // clipShape 统一裁剪，不受这里影响。
        .background(.ultraThinMaterial, in: Rectangle())
        .contentShape(Rectangle())
        // ⚠️ 必须显式可命中：本层下方 C 的内容视图已被 `.allowsHitTesting(false)`
        // 禁用（虚化 + 禁交互），若本层挂在它上面会连 overlay 一起失去命中能力 ——
        // 点击送不到 PinField，autoFocus 又因 nonactivatingPanel 非 key 轮询失败，
        // 表现正是「折叠态分区（work / myself）无法输入密码、连光标都没有」。
        // 现在本层挂在独立的 B+C 容器上，再显式声明一次，杜绝上层继承禁用。
        .allowsHitTesting(true)
        .onReceive(timer) { now = $0 }
    }

    /// 眼睛闭上：四位都是星号。眼睛睁开：已输入的显示数字，空位换成下划线。
    private func starText(at index: Int) -> String {
        guard pinRevealed else { return "*" }
        guard index < pin.count else { return "_" }
        let i = pin.index(pin.startIndex, offsetBy: index)
        return String(pin[i])
    }

    /// 正数下移。星号和下划线的墨水不在字框中间，各自补一点，数字保持原位。
    private func glyphShift(_ glyph: String) -> CGFloat {
        switch glyph {
        case "*": return 4
        case "_": return -3
        default: return 0
        }
    }

    private func submit() {
        guard pin.count == 4, remaining <= 0 else { return }
        let result = AppDelegate.shared?.verifyPasscode(id, pin: pin)
        switch result {
        case .ok, .none, .some(.noPassword):
            // noPassword 不该出现（gate 只在有密码时渲染），兜底当成功清掉。
            message = ""
            pin = ""
        case .wrongPin:
            message = "密码不对，请重试"
            pin = ""
        case .locked(let secs):
            message = "输错太多，\(secs) 秒后再试"
            pin = ""
        }
    }

}

// MARK: - 遮挡层按钮（主次同款）

private enum GateButtonStyle: Equatable {
    case primary
    case secondary
}

/// 遮挡层内所有按钮统一用自绘样式：固定同宽同高、圆角 6、无系统焦点高亮。
/// 主按钮用 accent 填充，次按钮用浅底+描边，二者并排时层级清晰但不割裂。
private struct GateButton: View {
    let title: String
    let style: GateButtonStyle
    var enabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: AppType.gateFont, weight: style == .primary ? .medium : .regular))
                .foregroundStyle(style == .primary ? Color.white : Color.secondary)
                .frame(width: 108, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(style == .primary
                              ? Color.accentColor.opacity(enabled ? 1 : 0.45)
                              : Color.secondary.opacity(0.08))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color.secondary.opacity(style == .primary ? 0 : 0.25),
                                lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .focusable(false)
        .disabled(!enabled)
    }
}
