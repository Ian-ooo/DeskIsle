import AppKit
import Foundation
import LocalAuthentication

/// 忘记密码的系统确认结果。放在类上，异步回调写这里，设置面板才能刷新。
final class ForgotGate: ObservableObject {
    @Published var ready = false
    @Published var message = ""
}

/// 忘记 PIN 后的本机身份确认。
///
/// 每次都走系统级 `deviceOwnerAuthentication`（Touch ID 或登录密码）。
/// Keychain 里还有恢复记录也不能跳过，也不把已存的 PIN 显示出来。
enum PasscodeAuth {
    /// 必须留到系统框关掉。提前释放的话，框还能点，但结果不会回到调用方。
    private static var retainedContext: LAContext?

    static func verifyLocalIdentity(
        reason: String = "确认本机身份后重置分区密码",
        completion: @escaping (Bool) -> Void
    ) {
        let context = LAContext()
        context.localizedCancelTitle = "取消"
        context.localizedFallbackTitle = "使用登录密码"

        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            DispatchQueue.main.async { completion(false) }
            return
        }

        retainedContext = context
        let prompt = {
            // 菜单栏应用（.accessory）不切到普通应用时，系统框能点成功，
            // 回调却直接拿到失败，设置面板就像没反应。
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in
                DispatchQueue.main.async {
                    if retainedContext === context { retainedContext = nil }
                    NSApp.setActivationPolicy(.accessory)
                    AppDelegate.shared?.revealSettingsPanel()
                    completion(ok)
                }
            }
        }
        if Thread.isMainThread {
            prompt()
        } else {
            DispatchQueue.main.async(execute: prompt)
        }
    }
}
