import Foundation

/// 系统事件摆窗：只平移 origin，**绝不改 width/height**。
///
/// 插拔 / 唤醒 / 启动 settle 时，可见区可能是中间态；若用「夹进可见区」去改 size，
/// 会把已保存的高分区压矮、宽分区压窄，表现为「拔插外接屏宽高又变了」——
/// 即便配置未落盘，窗口看起来也已经坏了。用户口径：已保存几何只在用户创建 /
/// 拖动 / 缩放时改写；系统事件按原尺寸摆放。
public enum FramePlacement {

    /// Cocoa 左下原点。返回新的 origin；调用方保持原 w/h。
    ///
    /// - 窗口比可见区更宽/更高：钉在可见区左/上沿，允许另一侧伸出（保住标题栏）。
    /// - 否则把 origin 夹进可见区，使整窗落在 bounds 内。
    public static func originPreservingSize(
        x: Double, y: Double, width: Double, height: Double,
        boundsX: Double, boundsY: Double, boundsW: Double, boundsH: Double
    ) -> (x: Double, y: Double) {
        let maxX = boundsX + boundsW
        let maxY = boundsY + boundsH
        var ox = x
        var oy = y

        if width >= boundsW {
            ox = boundsX
        } else {
            ox = min(max(ox, boundsX), maxX - width)
        }

        if height >= boundsH {
            // 顶边对齐可见区顶，底部可伸出 —— 标题栏仍在屏内
            oy = maxY - height
        } else {
            oy = min(max(oy, boundsY), maxY - height)
        }
        return (ox, oy)
    }

    /// 两点矩形是否在容差内相等（用于跳过无意义 setFrame，减闪烁）。
    public static func nearlyEqual(
        x1: Double, y1: Double, w1: Double, h1: Double,
        x2: Double, y2: Double, w2: Double, h2: Double,
        epsilon: Double = 0.5
    ) -> Bool {
        abs(x1 - x2) <= epsilon
            && abs(y1 - y2) <= epsilon
            && abs(w1 - w2) <= epsilon
            && abs(h1 - h2) <= epsilon
    }
}
