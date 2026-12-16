import Foundation
import Combine
import CoreGraphics
import DeskIsleCore
import DeskIsleLayout   // LayoutEngine.normalizedAlignMode：排列模式归一化

extension Config {
    // MARK: - 历史快照（滚动备份）


    /// 快照目录（与配置同级的 `history/`）
    var historyDirectory: URL {
        url.deletingLastPathComponent().appendingPathComponent("history", isDirectory: true)
    }

    /// 把当前磁盘上的配置复制一份进历史目录。写新内容**之前**调用，
    /// 因此快照内容永远是「上一次已知可用的状态」。
    func pushHistorySnapshot(force: Bool = false) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return }
        let now = Date()
        guard ConfigHistory.shouldSnapshot(now: now,
                                           lastHistoryAt: lastHistoryAt,
                                           minInterval: historyMinInterval,
                                           force: force) else { return }
        lastHistoryAt = now

        try? fm.createDirectory(at: historyDirectory, withIntermediateDirectories: true)
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        let base = fmt.string(from: now)
        // 同一秒内撞名时逐层加后缀：直接 `copyItem` 到已存在的目标会走 `try?` 静默失败，
        // 结果是「旧配置已经被覆盖、可回滚的那一版却没写成」，且没有任何报错。
        var index = 0
        var dest = historyDirectory.appendingPathComponent(
            ConfigHistory.snapshotFileName(base: base, collisionIndex: index))
        while fm.fileExists(atPath: dest.path) {
            index += 1
            dest = historyDirectory.appendingPathComponent(
                ConfigHistory.snapshotFileName(base: base, collisionIndex: index))
        }
        try? fm.copyItem(at: url, to: dest)
        pruneHistory()
    }

    /// 只保留最近 `historyKeepCount` 份（按文件名倒序，文件名是零填充时间戳，可直接比较）。
    func pruneHistory() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: historyDirectory,
                                                      includingPropertiesForKeys: nil)
            .filter({ $0.pathExtension == "json" })
            .sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) else { return }
        for stale in files.dropFirst(historyKeepCount) {
            try? fm.removeItem(at: stale)
        }
    }

    /// 可用的历史快照，按时间**倒序**（最新的在前）。
    func availableHistory() -> [URL] {
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(at: historyDirectory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// UI 关心的变更：会触发 SwiftUI 重渲染。
    func updateUI(_ mutate: (inout [String: Any]) -> Void) {
        var r = raw
        mutate(&r)
        raw = r
        revision += 1
        // 待办内容可能在任意一次 updateUI 里被改写（增删改 / 完成 / 改到期日）。
        // 整体作废最省心，代价只是下一次 body 重算一次。
        todoBadgeInfo.removeAll()
        todoBadgeAt.removeAll()
    }

    /// 静默变更（如拖动位置）：不触发重渲染。
    func updateQuiet(_ mutate: (inout [String: Any]) -> Void) {
        var r = raw
        mutate(&r)
        raw = r
    }

}
