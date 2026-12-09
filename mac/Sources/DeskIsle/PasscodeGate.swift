import SwiftUI
import DeskIsleCore

/// 内容区上的密码遮挡层：半透明底 + 居中的 4 位 PIN 输入框。
///
/// 只盖内容区，标题栏不受影响 —— 分区仍可从标题栏拖动（项目铁律：分区只能从标题栏拖）。
/// 状态由 `PasscodeState.shared` 驱动：验证成功后 `isLocked` 变 false，本层自动消失。
///
/// 文案刻意不出现「解锁」二字：标题栏最左侧的「锁定 / 解锁该分区」是**位置锁**，
/// 与本层的**内容遮挡**是两套独立机制。两者共用一个词会让用户以为输入 PIN 是在解锁位置。
/// 因此这里统一说「查看内容 / 重设密码」，图标也从锁换成手掌遮挡。
struct PasscodeGate: View {
    let id: String
    private let fieldWidth: CGFloat = 180

    @ObservedObject private var state = PasscodeState.shared
    @State private var pin = ""
    @State private var message = ""
    @State private var now = Date()
    @State private var showReset = false
    @State private var resetPin = ""
    @State private var resetConfirm = ""
    @State private var resetMessage = ""

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var remaining: Int { state.lockedSeconds(id) }
    private var canSubmit: Bool { pin.count == 4 && remaining <= 0 }

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.secondary)

            if showReset {
                PinField(text: $resetPin, placeholder: "输入密码", autoFocus: true,
                         fontSize: AppType.gateFont)
                    .frame(width: fieldWidth)

                PinField(text: $resetConfirm, placeholder: "再次确认",
                         fontSize: AppType.gateFont)
                    .frame(width: fieldWidth)

                if !resetMessage.isEmpty {
                    Text(resetMessage)
                        .font(.system(size: AppType.gateFont))
                        .foregroundStyle(.red)
                }

                HStack(spacing: 10) {
                    GateButton(title: "取消", style: .secondary) { cancelReset() }
                    GateButton(title: "确认重置", style: .primary,
                               enabled: resetPin.count == 4 && resetConfirm.count == 4) {
                        reset()
                    }
                }
            } else {
                // 4 位数字输入：PinField 原生硬限制（界面里最多 4 位，粘贴也拦）。
                // 圆角边框样式与「宽高设置」等设置面板输入框一致（roundedBezel）。
                PinField(text: $pin, placeholder: "输入密码",
                         isEnabled: remaining <= 0, autoFocus: true,
                         fontSize: AppType.gateFont,
                         onSubmit: submit)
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

                // 主次按钮同宽同高、并排一行；自绘样式不依赖系统 buttonStyle，
                // 避免分区窗口激活时出现「默认按钮 / 焦点」高亮。
                HStack(spacing: 10) {
                    GateButton(title: "查看内容", style: .primary, enabled: canSubmit) {
                        submit()
                    }
                    GateButton(title: "重设密码", style: .secondary) {
                        beginReset()
                    }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial)
        .contentShape(Rectangle())
        .onReceive(timer) { now = $0 }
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

    private func beginReset() {
        message = ""
        if AppDelegate.shared?.hasPasscodeRecovery(id) == true {
            showReset = true
            resetMessage = ""
            return
        }
        // 换机 / 换账户导致本机恢复记录不存在：用系统级身份确认兜底。
        PasscodeAuth.verifyLocalIdentity { ok in
            if ok {
                showReset = true
                resetMessage = ""
            } else {
                message = "未能确认本机身份，未重置"
            }
        }
    }

    private func cancelReset() {
        showReset = false
        resetPin = ""
        resetConfirm = ""
        resetMessage = ""
        message = ""
    }

    private func reset() {
        guard resetPin.count == 4 else {
            resetMessage = "请输入 4 位数字"
            return
        }
        guard resetPin == resetConfirm else {
            resetMessage = "两次输入不一致"
            return
        }
        guard AppDelegate.shared?.resetPasscode(id, pin: resetPin) == true else {
            resetMessage = "重置失败"
            return
        }
        showReset = false
        resetPin = ""
        resetConfirm = ""
        resetMessage = ""
        pin = ""
        message = "密码已重置，请用新密码查看"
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
