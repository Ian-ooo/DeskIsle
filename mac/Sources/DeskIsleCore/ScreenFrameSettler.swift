import Foundation

/// **帧稳定确认**：换分辨率 / 唤醒过渡的判定闸门（两端口径：mac / Windows）。
///
/// ## 为什么需要它
/// 唤醒过程中 macOS 会先报一个**中间态 frame**（EDID 握手 1.0~1.8s），再落到
/// 最终缩放档位；Windows 的 `DisplaySettingsChanged` 同样会在过渡期连发多次。
/// 如果观察到一次几何变化就立刻做宽度重映射 / 高度夹取并落盘，尺寸会被
/// 中间态永久改坏 —— 高度是「只缩不放」，中间态夹掉的再也回不来，
/// 这正是「开屏后分区大小又变了」的来路。
///
/// ## 判据（调用方 AppDelegate / App.xaml.cs 两端同源，改动必须两端同步）
/// （`scripts/crosscheck` 只对拍排版算法，不覆盖本闸门。）
/// - 本次观察 == 上次观察（连续两次一致）且 ≠ 稳定基线 → **确认**换档，
///   返回每屏 `(旧, 新)` 供重映射；
/// - 本次观察 != 上次观察 → **仍在过渡**，只登记、推迟确认，配置一个字节都不写；
/// - 基线里没有的键（新插的屏）→ 计入 `changedKeys` 但**不产生 confirmed**
///   （没有「旧值」可映射），由调用方在稳定后把基线整体采纳为当前几何。
/// - 基线里多出来的键（拔掉的屏）不在本判定里处理 —— 调用方按需清理。
public enum ScreenFrameSettler {

    public struct Decision<Key: Hashable, Frame: Equatable> {
        /// 确认换档的屏 → (旧几何, 新几何)。只有「连续两次一致且 ≠ 基线」才非空。
        public var confirmed: [Key: (old: Frame, new: Frame)] = [:]
        /// 几何仍在变（本次观察与上次不一致）→ 调用方必须推迟一切落盘动作。
        public var transitioning: Bool = false
        /// 与稳定基线不同的键（含新插屏、含未确认的过渡态）。
        public var changedKeys: Set<Key> = []
    }

    public static func decide<Key: Hashable, Frame: Equatable>(
        stable: [Key: Frame],
        lastObserved: [Key: Frame],
        current: [Key: Frame]
    ) -> Decision<Key, Frame> {
        var d = Decision<Key, Frame>()
        for (k, f) in current where stable[k] != f {
            d.changedKeys.insert(k)
        }
        d.transitioning = (current != lastObserved)
        if !d.transitioning {
            for k in d.changedKeys {
                if let old = stable[k] {
                    d.confirmed[k] = (old, current[k]!)
                }
            }
        }
        return d
    }
}
