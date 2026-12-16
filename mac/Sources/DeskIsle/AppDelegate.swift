import AppKit
import ApplicationServices
import Carbon
import SwiftUI
import ServiceManagement
import DeskIsleCore
import DeskIsleLayout

extension Notification.Name {
    static let portalFolderChanged = Notification.Name("DeskIsle.portalFolderChanged")
    /// 让某个分区的文件列表**全选**（⌘A）。object = 分区 id。
    static let portalSelectAll = Notification.Name("DeskIsle.portalSelectAll")
    /// 清空某个分区的选中（Esc）。object = 分区 id。
    static let portalClearSelection = Notification.Name("DeskIsle.portalClearSelection")
    /// 请求某个分区给「唯一选中项」弹重命名框（Enter）。object = 分区 id。
    static let portalRequestRename = Notification.Name("DeskIsle.portalRequestRename")
    /// 「活跃分区」变了 —— 选区的作用域。object = 活跃分区 id；
    /// **点到分区之外时为 nil**（此时所有分区的选区一律失效）。
    /// 判据见 `FileSelectionScope.shouldClear`，各分区自己决定要不要清。
    static let portalActivePartitionChanged = Notification.Name("DeskIsle.portalActivePartitionChanged")
    /// 映射文件夹首字母/按键即时跳转定位（Type-to-Select）。object = 分区 id, userInfo = ["char": String]
    static let portalQuickSelect = Notification.Name("DeskIsle.portalQuickSelect")
    /// 映射文件夹方向键导航。object = 分区 id, userInfo = ["direction": String, "shift": Bool]
    static let portalArrowNavigate = Notification.Name("DeskIsle.portalArrowNavigate")
    /// 映射文件夹深度键盘流：返回上一层目录（⌘↑ 或 鼠标侧键）。object = 分区 id
    static let portalNavigateParent = Notification.Name("DeskIsle.portalNavigateParent")
    /// 映射文件夹深度键盘流：下钻进入选中文件夹/打开（⌘↓ 或 ⌘O）。object = 分区 id
    static let portalEnterSelected = Notification.Name("DeskIsle.portalEnterSelected")
    /// 让某个分区的搜索框**放弃焦点**。object = 分区 id。
    /// 由「用户点了输入框以外的地方」触发 —— SwiftUI 的 `@FocusState` 在
    /// nonactivatingPanel 下不会自己释放，只能显式推它一把（见 `releaseTextFocus`）。
    static let portalResignTextFocus = Notification.Name("DeskIsle.portalResignTextFocus")
    /// 辅助功能授权状态变化了（用户在系统设置里勾选 / 取消勾选）。设置面板据此刷新显示。
    static let accessibilityTrustChanged = Notification.Name("DeskIsle.accessibilityTrustChanged")
}

// 排版基准 `Layout`、尺寸口径 `PartitionMetrics`、坐标解算 `LayoutEngine`
// 均位于 LayoutEngine.swift —— 三端共享的数值只在一处定义。

extension NSScreen {
    /// 稳定的显示器标识。多显示器下用它把顶栏与分区归属到具体屏幕，
    /// 避免用 `NSScreen.main`（随焦点漂移）或数组下标（插拔后错位）判定。
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

/// 视图型托盘菜单项：点击不会关闭 NSMenu（实现「保持托盘菜单不收起、可连续编辑」）。
/// 自绘标题 + 左侧勾选标记 + hover 高亮，外观对齐原生菜单项。
final class ToggleMenuItemView: NSView {
    private let title: String
    private var hovering = false { didSet { needsDisplay = true } }

    /// 勾选态，set 后自动重绘。
    var isOn: Bool = false { didSet { needsDisplay = true } }
    /// 点击回调。
    var onToggle: (() -> Void)?

    init(title: String, isOn: Bool, onToggle: @escaping () -> Void) {
        self.title = title
        self.isOn = isOn
        self.onToggle = onToggle
        super.init(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        wantsLayer = true
        // 菜单比 view 宽时自动拉伸填满，保证勾选标记始终贴菜单右缘
        autoresizingMask = [.width]
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func draw(_ dirtyRect: NSRect) {
        if hovering {
            NSColor.controlAccentColor.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: 5, yRadius: 5).fill()
        }
        let fg: NSColor = hovering ? .white : .labelColor
        // 勾选标记画在右侧（不占左侧列，保证标题与原生菜单项左对齐）
        if isOn, let check = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(hierarchicalColor: fg)) {
            check.draw(in: NSRect(x: bounds.width - 20, y: (bounds.height - 11) / 2, width: 11, height: 11))
        }
        // 标题左缘 15pt：与原生菜单项文字左缘对齐（实测校准值，原生项 ≈ 菜单左缘 +16pt）
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: fg
        ]
        (title as NSString).draw(at: NSPoint(x: 15, y: (bounds.height - 16) / 2), withAttributes: attrs)
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) {
        // 视图型菜单项不会因点击关闭菜单；在 mouseDown 触发，保证可靠单次触发
        onToggle?()
    }

    /// 吞掉 mouseUp（不调 super）：
    /// 显式 `menu.popUp(...)` 的菜单跟踪循环若收到 mouseUp，会把这一项判定为「已选中」并收起菜单；
    /// 不向上传递即可让菜单保持打开 —— 与 `statusItem.menu` 模式下的行为一致，
    /// 实现「切换类项可连续点击、菜单不收起」。
    override func mouseUp(with event: NSEvent) {
        // 有意不调用 super
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static weak var shared: AppDelegate?

    let config: Config
    var panels: [PartitionPanel] = []

    /// 按 ID 取分区窗口 —— batch 之外的单点访问走这里（`panels` 不外露）。
    func panel(for id: String) -> PartitionPanel? {
        panels.first { $0.partitionID == id }
    }
    /// 每台显示器一个顶栏实例（键 = CGDirectDisplayID）。
    /// 多屏下各屏顶栏只控制本屏分区（显隐 / 对齐 / 新建），互不干扰。
    var topBars: [CGDirectDisplayID: TopBarPanel] = [:]
    var statusItem: NSStatusItem?
    /// 状态栏菜单（不用 `statusItem.menu`，改由 `statusButtonClicked` 显式定位弹出）
    var statusMenu: NSMenu?
    var globalMouse: Any?
    var localMouse: Any?
    var hotKeyRef: EventHotKeyRef?
    /// 搜索快捷键的独立注册引用（与显示/隐藏热键分开，见 `installSearchHotkey`）
    var searchHotKeyRef: EventHotKeyRef?
    var saveWork: DispatchWorkItem?
    var snapWork: DispatchWorkItem?
    /// hover 展开（hoverPeek）进行中：抑制 didMove 的写配置/吸附/保存副作用。
    var isHoverPeeking = false
    /// 程序性重排（align / realign / ensurePartitionsInBounds）正在移动窗口。
    /// 这类移动不是用户拖动，不应触发「拖动停止后吸附」——否则吸附会用另一套基准
    /// 把刚排好的坐标改写偏（新建分区间隔偏小即由此而来）。
    var isProgrammaticMove = false
    /// 用户正在用标题栏拖分区（由 `PartitionPanel` 在越过拖动阈值时置位）。
    /// **只有这时** `panelDidMove` 才允许改写 `screenKey` —— 系统因插拔/排列变化
    /// 挪动窗口也会发 `didMove`，绝不能当成「用户拖到了另一块屏」。
    var isUserDraggingPartition = false
    /// 显示器几何过渡中：从收到 `didChangeScreenParameters` / 唤醒通知起，
    /// 到 `performScreenStabilizationAndHeal` 结束。此间忽略 `panelDidMove` 落盘。
    var isDisplayGeometryTransition = false
    /// 冷启动几何尚未经帧稳定确认：高度「只缩不放」的落盘延后到确认之后，
    /// 避免登录早期 `visibleFrame`/缩放档位中间态把高度永久写矮。
    var launchGeometryPending = false
    var launchGeometrySettleWork: DispatchWorkItem?
    /// 托盘菜单的视图型切换项引用（菜单打开时同步勾选态）。
    var hidePartitionView: ToggleMenuItemView?
    var lockView: ToggleMenuItemView?
    var alignViews: [String: ToggleMenuItemView] = [:]
    var topBarView: ToggleMenuItemView?
    /// 「布局预设」子菜单：条目按光标所在屏动态重建（预设是按屏的，且会增删）
    var layoutPresetMenu: NSMenu?

    override init() {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/deskisle")
        self.config = Config(url: dir.appendingPathComponent("deskisle_config.json"))
        super.init()
        AppDelegate.shared = self
    }

    // MARK: - 生命周期

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 系统默认的 tooltip 延迟是 1500ms —— 悬停后要「定住」一秒半才出提示，
        // 体感就是「没有提示」（实测 1503ms）。收到 450ms（实测 457ms）：
        // 换到另一个提示区会重置计时，所以扫过一排图标仍不会乱闪，但停一下就能看到。
        // 用 register 而非 set：只填「用户没设过」的空位 —— 用户自己改过就尊重用户的设置。
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 450])

        // 屏幕环境注入必须在 `config.load()` **之前**：加载时会跑结构迁移，
        // 而 v4 迁移（屏标识改用稳定键）要靠「这坨坐标装得下哪块屏」来判定归属。
        // `standardColumnWidth`（该屏的标准列宽）是归属判据里最硬的指纹 ——
        // 364 只可能生于 1920 的屏，1680 的屏算出来是 316（见 ScreenKeyMigration）。
        config.liveScreenGeometries = { [weak self] in
            guard let self else { return [] }
            return NSScreen.screens.map { scr in
                var g = ScreenIdentity.geometry(for: scr)
                g.standardColumnWidth = Double(self.standardPartitionWidth(for: scr))
                return g
            }
        }
        config.stableKeyForDisplay = { ScreenIdentity.stableKey(forDisplayID: $0) }
        config.load()
        // 密码空闲自动锁的时长来源：读配置里的 settings.passcodeAutoLockMinutes（0=关闭）。
        passcodeState.autoLockMinutes = { [weak self] in
            self?.config.passcodeAutoLockMinutes ?? PasscodeAutoLock.defaultMinutes
        }
        // 徽标要数「用户当前看到的那个目录」：视图与徽标必须同源，否则一进子目录
        // 就会出现「上面写 10、下面列 3 个」。浏览路径只活在 AppDelegate 里，故在此注入。
        // ⚠️ 必须在 rebuild() **之前**接好：面板一建出来就会渲染第一帧的徽标，
        // 那时若还没注入，徽标会退回「配置里的根目录」去数。
        config.portalCountPath = { [weak self] id in
            self?.effectiveBrowsePath(id) ?? ""
        }
        // 配置结构升级过（或首次运行）就立刻落盘一次，把版本号写进文件。
        // 放在 rebuild 之前：后续所有读取都以补齐后的结构为准。
        if config.didMigrate { config.save() }
        // 分区还没有创建屏时，用当前 screenKey 补上。
        if config.ensureCreatedScreenKeys() { config.save() }
        // ⚠️ 启动 / 插拔 / 唤醒都不得把夹取结果写入 x/y/width/height。
        // 登录早期 visibleFrame 常是过渡态；先按配置建窗，必要时只做**窗口级**
        // 临时夹取。帧稳定后仍按已保存的归属屏 + 本地坐标摆窗（见
        // `scheduleLaunchGeometrySettle`），不改配置。
        rebuild()
        setupStatusItem()
        startMouseMonitors()
        registerHotkey()
        installFileKeyRouting()
        startFolderWatching()
        startConfigWatching()
        startScreenObservation()
        applyTemporaryLaunchClamps()
        scheduleLaunchGeometrySettle()
        NotificationCenter.default.addObserver(self, selector: #selector(appDidResignActive),
                                               name: NSApplication.didResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appDidBecomeActive),
                                               name: NSApplication.didBecomeActiveNotification, object: nil)
        applyToolTipPolicy()
        showAll()
    }

    /// 由 `PartitionPanel` 在标题栏拖动越过阈值 / 松手时调用。
    func setUserDraggingPartition(_ active: Bool) {
        isUserDraggingPartition = active
    }

    // MARK: - 悬停提示策略

    /// 重新下发「应用在后台也显示 tooltip」策略。
    ///
    /// 两个面板的 `init` 里已经设过；这里补一次是因为 Apple 注明：
    /// **该属性的改动要到窗口下一次 active 状态变化才生效**，
    /// 所以在应用激活 / 退活这两个时点各补一次，保证切换后策略确实吃到。
    func applyToolTipPolicy() {
        for p in panels { p.allowsToolTipsWhenApplicationIsInactive = true }
        for (_, tb) in topBars { tb.allowsToolTipsWhenApplicationIsInactive = true }
    }

    @objc func appDidBecomeActive() {
        applyToolTipPolicy()
        // 应用回到前台时，AppKit 会把 key window 交给它认定的「第一个可成 key 的窗口」
        // （实测常常是顶栏 TopBarPanel）。此时用户上一次交互的分区已经 raise 过、却拿不到键盘，
        // 表现就是「分区明明是选中态，快捷键却一个都不灵」——所以这里必须显式补一次 makeKey。
        if QuickPreview.shared.isShowing { return }
        if let id = raisedPanelID {
            panels.first(where: { $0.partitionID == id })?.makeKey()
        }
        if AXIsProcessTrusted() {
            if globalMouse != nil { stopCursorFallbackPoll() }
        } else {
            startCursorFallbackPoll()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        saveNow()
        stopFolderWatching()
        stopConfigWatching()
    }

    // 存储属性集中留在类型声明里。Swift 扩展不能放存储属性。
    /// 「归属屏此刻不在线」的分区 id。
    ///
    /// 这类分区的窗口被**临时寄放**在别的屏上（否则用户既看不见也摸不到），
    /// 但**归属与坐标一个字都不改写**：等那块屏回来（登录早期外接屏要 1~2 秒才枚举出来），
    /// 它们会被原样搬回去。上一版正是在这里把 `screenId` 改写成当前主屏，
    /// 于是「一次重启」就永久丢掉了外接屏的归属。
    var orphanedPartitions: Set<String> = []
    /// 插拔后 AppKit 可能在 heal 之后迟到压缩窗口；延迟补救，但**仅在检测到偏离时** setFrame。
    /// 次数压到两次（0.6s / 1.8s），覆盖握手尾巴，避免 0.45/1.2/2.5 三次必刷。
    var postHealReassertWork: [DispatchWorkItem] = []
    var settingsPanel: NSPanel?
    /// 模态面板「真的被关掉」的监听令牌（见 `presentSettingsPanel`）
    var settingsCloseToken: NSObjectProtocol?
    /// 当前处于点击层的分区 id。nil = 没有分区被点中。钉住的分区不记在这里。
    var raisedPanelID: String?
    var configPoll: DispatchSourceTimer?
    var configStream: FSEventStreamRef?
    var lastKnownConfigMtime: Date?
    /// 当前正在缩放（或鼠标悬停在缩放手柄上）的分区 ID。
    /// 缩放期间 panel.canDragWindow 保持 false（标题栏也不许拖），且 hitTest 绝不穿透该窗口。
    var activeResizingID: String?
    /// 每个 portal 分区**当前正在浏览**的目录。
    ///
    /// 子文件夹浏览是 `PortalView` 内部的 `@State`，AppDelegate 看不到；而「自适应高度」
    /// 必须按**用户当前看到的内容**度量，否则在子文件夹里点自适应会拿根目录的条目数去算。
    /// 因此由 PortalView 在进入 / 退出子文件夹时上报，值为根目录时不留条目。
    var portalBrowsePaths: [String: String] = [:]
    /// PortalView 上报的**文件操作上下文**（可见条目 / 选中条目 / 当前目录）。
    ///
    /// 键盘意图判据需要「当前选中了几个」才能回答，而选中态是 `PortalView` 内部的
    /// `@State`，AppDelegate 看不到 —— 所以由视图在选区变化时上报一份快照。
    /// 详见 `FileOperations.swift`。
    var portalContexts: [String: FileOpContext] = [:]
    /// 应用级 keyDown 路由器的监视器令牌（见 `installFileKeyRouting`）。
    /// 之所以必须是应用级：`PartitionPanel.sendEvent` 只在窗口是 key window 时才跑，
    /// 而分区（`.nonactivatingPanel`）随时会被系统拿走 key —— 那之后所有文件快捷键都会失灵。
    var fileKeyMonitor: Any?
    /// 当前有哪些分区的 SwiftUI 文本输入（搜索框）正在持有焦点。
    /// ⚠️ 不用 `firstResponder` 猜的原因见 `isTextInputActive(in:)`。
    var portalTextFocus: Set<String> = []
    /// 密码状态机（内存态，重启即重新锁定）。
    let passcodeState = PasscodeState.shared
    var screenChangeDebounceWork: DispatchWorkItem? = nil
    /// 是否处于「睡眠 → 唤醒」周期。**只由睡眠/唤醒通知设置**。
    /// 唤醒时 macOS 会先报 EDID 握手中间态 frame（1.0~1.8s），必须走稳定确认，
    /// 否则中间态会被当成最终分辨率写进配置；而用户**主动**切分辨率时 frame 一次到位，
    /// 可以立即换算 + 摆窗，消除「先变化、再适配」的两段式跳变。
    /// 睡眠**开始**就置位（不只是 wake），覆盖「屏幕参数通知早于 didWake 到达」的时序。
    var wakeSettlePending = false
    /// 主动换档轮询的代号：每次 screenParametersChanged 递增，让上一轮未完成的
    /// 帧落地轮询自动失效（新通知到来时旧的轮询不能继续跑）。
    var screenChangeGeneration = 0
    /// 每块显示器**确认稳定**的几何 —— 「同 ID 换分辨率」判定的基准。
    /// displayID 稳定键解决的是「重启后 ID 重编」，但还有一类坑 ID 检测不到：
    /// **同一块屏换了缩放分辨率**（休眠唤醒后 macOS 换 scaled mode 很常见，
    /// 实测 1680×1050 → 1920×1200）。此时 `didChangeScreenParameters` 会通知，
    /// 但 displayID 没变，现有「归属屏在线就不动」的判断会当成无事发生 ——
    /// 而 macOS 自己在模式切换时挪过的窗口并不会按配置摆回来，
    /// 表现就是「唤醒后分区整体漂移」。对策：frame 变了就把该屏上的分区按配置
    /// 坐标重铺（配置由拖动实时回写，是最新的）。
    var stableScreenFrames: [CGDirectDisplayID: CGRect] = [:]
    /// 上一次 heal 观察到的每屏几何（含**过渡态**）。
    /// 唤醒过程中 macOS 会先报一个中间态 frame 再落到最终缩放档位（EDID 握手
    /// 1.0~1.8s），如果观察到一次变化就立刻做宽度重映射 / 高度夹取并落盘，
    /// 尺寸会被中间态永久改坏 —— 高度是「只缩不放」，中间态夹掉的再也回不来，
    /// 这正是「开屏后分区大小又变了」的来路。所以重映射只在「连续两次观察
    /// frame 一致」后才执行（见 `performScreenStabilizationAndHeal` 的 1.5/1.6）。
    var lastObservedFrames: [CGDirectDisplayID: CGRect] = [:]
    /// 帧稳定确认定时器：怀疑换分辨率后，隔一段时间再观察一次，两次一致才动手。
    var resizeConfirmWork: DispatchWorkItem? = nil
    /// 两次观察的最小间隔（秒）。要盖过 EDID 握手 + 缩放档位切换的最坏时延
    /// （实测唤醒过渡最长约 1.8s）：取 2.0s 后，哪怕中间态恰好稳定了一阵，
    /// 也会在它被真实档位替换后被识别成「仍在变」而继续推迟。
    /// 代价是真实换分辨率最多晚 ~2.5s 生效 —— 相对「尺寸被中间态永久改坏」可接受。
    let resizeConfirmDelay: TimeInterval = 2.0
    /// 授权状态轮询定时器。**只在设置面板打开期间存在**（关闭时撤销）。
    var axTrustTimer: Timer?
    /// 上一次观测到的授权状态 —— 只在**变化**时重装监视链，避免每秒白重装一次。
    var lastAXTrusted = false
    /// 兜底：没有全局鼠标监视器或缺授权时，用轮询顶上命中裁决。
    ///
    /// ## ⚠️ 这里为什么只能是轮询（NSTrackingArea 结构性不可用）
    /// 未被命中的分区是 `ignoresMouseEvents = true`（穿透，桌面挂件本分），
    /// 而**穿透窗口收不到任何鼠标事件** —— 包括 tracking area 的 `mouseEntered`。
    /// 于是「光标从桌面进入分区」这个最该被感知的时刻，恰恰是窗口听不见的时刻。
    /// 真要事件驱动只能靠全局监视器，而那需要辅助功能授权。
    /// 所以轮询是**无授权时唯一可行的路径**，能做到的是让它尽可能便宜（见下）。
    ///
    /// ## 两档周期（自适应）
    /// 裁决结果只取决于「光标位置 + 窗口几何 + 隐藏屏集合」。三者都没变时
    /// 任何计算都是纯浪费（实测静止占绝大多数时间）：
    /// - 任一在变 → 100ms（保持手感）
    /// - 全部静止 → 1s（每秒确认一次「确实什么都没变」）
    /// 于是常驻唤醒从每秒 10 次降到 1 次；且静止那次是早退，几乎不耗 CPU。
    var cursorPollWork: DispatchWorkItem?
    var lastHitState: HitState?
    /// 当前生效的快捷键。注册失败会回退到上一个可用值。
    var currentShortcut: Shortcut = .default
    /// 当前生效的搜索快捷键。注册失败会回退到上一个可用值。
    var searchShortcut: Shortcut = .searchDefault
    let folderWatcher = FolderWatcher()
}

/// Carbon 全局热键回调。
///
/// 两个热键共用一个回调，靠 `EventHotKeyID.id` 区分：1 = 显示/隐藏分区，2 = 全局搜索。
/// 不按 id 分派的话，按搜索键会去切换显隐 —— 症状轻微但很莫名其妙。
func hotKeyHandler(_ callRef: EventHandlerCallRef?, _ event: EventRef?, _ userData: UnsafeMutableRawPointer?) -> OSStatus {
    var hkID = EventHotKeyID()
    let err = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                EventParamType(typeEventHotKeyID), nil,
                                MemoryLayout<EventHotKeyID>.size, nil, &hkID)
    guard err == noErr else {
        AppDelegate.shared?.toggleGhost()
        return noErr
    }
    switch hkID.id {
    case 2:  AppDelegate.shared?.openGlobalSearch()
    default: AppDelegate.shared?.toggleGhost()
    }
    return noErr
}

/// 配置目录的 FSEvents 回调。
///
/// 与 `FolderWatcher` 那支同理：回调必须是 C 函数指针、不能捕获上下文，
/// 因此做成文件作用域常量，靠 `context.info` 把 AppDelegate 实例带回来。
let configFSEventCallback: FSEventStreamCallback = { _, info, numEvents, eventPaths, _, _ in
    guard let info, numEvents > 0 else { return }
    let app = Unmanaged<AppDelegate>.fromOpaque(info).takeUnretainedValue()
    let paths = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] ?? []
    app.handleConfigEvent(paths: paths)
}
