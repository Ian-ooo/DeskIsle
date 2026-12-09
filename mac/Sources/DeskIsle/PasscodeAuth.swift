import Foundation
import LocalAuthentication

/// 忘记 PIN 后的本机身份确认。
///
/// 隐私遮挡不是加密产品，这道确认只用来防止旁人点一下「忘记密码」就把分区重设掉：
/// - 本机恢复记录存在（Keychain 能读到）时，由 AppDelegate 直接判定为当前账户，不再弹系统框；
/// - 恢复记录不存在时，才走系统级 `deviceOwnerAuthentication`（Touch ID 或登录密码）。
enum PasscodeAuth {
    static func verifyLocalIdentity(
        reason: String = "确认本机身份后重置分区密码",
        completion: @escaping (Bool) -> Void
    ) {
        let context = LAContext()
        context.localizedCancelTitle = "取消"
        context.localizedFallbackTitle = "使用登录密码"

        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            completion(false)
            return
        }

        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in
            DispatchQueue.main.async { completion(ok) }
        }
    }
}
