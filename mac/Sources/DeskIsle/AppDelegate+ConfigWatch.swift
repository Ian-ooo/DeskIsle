import AppKit
import ApplicationServices
import Carbon
import SwiftUI
import ServiceManagement
import DeskIsleCore
import DeskIsleLayout

extension AppDelegate {
    // MARK: - 配置热重载（FSEvents 事件驱动 + 极低频兜底）


    /// 事件驱动为主，轮询只作兜底。
    ///
    /// ## ⚠️ 历史结论的纠正（改这里前请先读完）
    /// 这里原先写着「目录监听不投递，故只能 1s mtime 轮询」。那个结论测的是
    /// **目录级 kevent / DispatchSource**，与 FSEvents 是两套彼此独立的机制。
    /// 2026-10-07 用最小用例复测 FSEvents（监听配置目录，模拟 save 的
    /// 「写 .tmp → rename」）：**全部投递**。同时 `FolderWatcher` 里的 portal 监听
    /// 早已跑在 FSEvents 上且工作正常 —— 同一台机器、同一个 API。
    /// 于是改为事件驱动，1s 轮询退为 15s 兜底（只防 FSEvents 在个别卷上不投递）。
    func startConfigWatching() {
        guard configPoll == nil, configStream == nil else { return }
        lastKnownConfigMtime = configFileMtime()
        let streamOK = installConfigStream()
        // 流在 = 15s 一次 stat（几乎永不触发，纯保险）；流不在 = 2s 轮询，行为与改造前一致。
        let interval: TimeInterval = streamOK ? 15 : 2
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + interval, repeating: interval)
        t.setEventHandler { [weak self] in self?.reloadConfigIfChanged() }
        t.resume()
        configPoll = t
        if !streamOK {
            NSLog("[DeskIsle] 配置目录 FSEvents 创建失败 → 回退 %gs mtime 轮询", interval)
        }
    }

    /// 监听配置**所在目录**（不能监听文件本身：save 走 rename，inode 会被换掉，
    /// 文件级 watcher 在第一次保存后就永久失效）。
    func installConfigStream() -> Bool {
        let dir = config.url.deletingLastPathComponent().path
        var context = FSEventStreamContext(version: 0,
                                           info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let flags = UInt32(kFSEventStreamCreateFlagUseCFTypes)
            | UInt32(kFSEventStreamCreateFlagFileEvents)
            | UInt32(kFSEventStreamCreateFlagNoDefer)
            | UInt32(kFSEventStreamCreateFlagWatchRoot)
        guard let s = FSEventStreamCreate(kCFAllocatorDefault,
                                          configFSEventCallback,
                                          &context,
                                          [dir] as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                                          0.2,
                                          FSEventStreamCreateFlags(flags)) else { return false }
        FSEventStreamSetDispatchQueue(s, .main)
        guard FSEventStreamStart(s) else {
            FSEventStreamInvalidate(s)
            FSEventStreamRelease(s)
            return false
        }
        configStream = s
        return true
    }

    /// FSEvents 回调（主队列）。只看配置文件自己 —— 目录里还有别的写入（历史记录等），
    /// 那些不该触发「重建全部窗口」。
    func handleConfigEvent(paths: [String]) {
        let name = config.url.lastPathComponent
        let hit = paths.contains { p in
            let last = (p as NSString).lastPathComponent
            // save 是「写 name.tmp → rename 成 name」，两条事件都带上 name 前缀
            return last == name || last.hasPrefix(name)
        }
        guard hit else { return }
        reloadConfigIfChanged()
    }

    func stopConfigWatching() {
        configPoll?.cancel()
        configPoll = nil
        if let s = configStream {
            FSEventStreamStop(s)
            FSEventStreamInvalidate(s)
            FSEventStreamRelease(s)
        }
        configStream = nil
    }

    func configFileMtime() -> Date? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: config.url.path)
        return (attrs?[.modificationDate] as? Date)
    }

    func reloadConfigIfChanged() {
        let mtime = configFileMtime()
        guard mtime != lastKnownConfigMtime else { return }
        lastKnownConfigMtime = mtime
        // 自己的 save() 也会改 mtime。距上次落盘 1.5 秒内的变更视为自己的
        // 写入，忽略——否则 save → reload → rebuild 的自触发死循环会把全部窗口
        // 反复重建（实测症状：窗口 id 变化、onscreen=false、分区闪没）。
        guard Date().timeIntervalSince(config.lastSaveTime) > 1.5 else { return }
        guard config.load() else { return }
        rebuild()
        syncHotkeysFromConfig()
        showAll()
    }

}
