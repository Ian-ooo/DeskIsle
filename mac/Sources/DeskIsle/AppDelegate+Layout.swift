import AppKit
import ApplicationServices
import Carbon
import SwiftUI
import ServiceManagement
import DeskIsleCore
import DeskIsleLayout

extension AppDelegate {
    // MARK: - 布局预设

    /// 把**指定屏**当前的分区布局存成命名预设（同屏同名 = 覆盖，即「用当前布局更新」）。
    ///
    /// 存的是**展开高度**：折叠只是临时查看态，若把 44pt 也存进布局，
    /// 从折叠状态保存的预设会把所有分区压扁。
    @discardableResult
    func saveLayoutPreset(named rawName: String, onScreenID sid: CGDirectDisplayID? = nil) -> String? {
        let name = LayoutPreset.normalize(name: rawName)
        guard !name.isEmpty else { return nil }
        let screen = resolvedScreen(sid)
        let entries: [LayoutPreset.Entry] = panels(on: screen).compactMap { p in
            let id = p.partitionID
            guard config.partition(id) != nil else { return nil }
            return LayoutPreset.Entry(id: id,
                                      x: config.num("x", of: id),
                                      y: config.num("y", of: id),
                                      width: config.num("width", of: id),
                                      height: config.num("height", of: id))
        }
        guard !entries.isEmpty else { return nil }
        config.saveLayoutPreset(LayoutPreset(name: name,
                                             screenID: screen.displayID,
                                             screenKey: ScreenIdentity.stableKey(forDisplayID: screen.displayID),
                                             alignMode: config.alignMode(forScreen: screen.displayID),
                                             entries: entries,
                                             savedAt: Date()))
        saveSoon(0.2)
        return name
    }

    /// 应用布局预设：把预设里**仍在本屏**的分区搬回原位，并恢复该屏的对齐模式。
    ///
    /// 只处理「当前就在预设那块屏上」的分区：坐标是屏幕相对的，把别的屏的分区硬搬过来
    /// 会连带触发跨屏 rebuild，而且用户多半并不想这样 —— 那种情况跳过即可。
    func applyLayoutPreset(_ preset: LayoutPreset) {
        // 稳定键优先：`screenID` 每次开机都会变，预设却要跨重启可用。
        let resolved = preset.screenKey.flatMap { ScreenIdentity.screen(forKey: $0) }
            ?? screen(id: preset.screenID)
        guard let target = resolved else {
            let alert = NSAlert()
            alert.messageText = "无法应用「\(preset.name)」"
            alert.informativeText = "该布局属于一块当前未连接的显示器。重新接入那块显示器后再试，或在它上面重新保存一份布局。"
            alert.alertStyle = .warning
            alert.addButton(withTitle: "好")
            _ = runAlert(alert, on: activeScreen())
            return
        }

        let sw = Double(target.frame.width), sh = Double(target.frame.height)
        let present = Set(panels(on: target).map { $0.partitionID })
        var coords: [(id: String, x: Double, y: Double, w: Double, h: Double)] = []
        var missing: [String] = []
        for e in preset.entries {
            guard config.partition(e.id) != nil, present.contains(e.id) else {
                missing.append(e.id)
                continue
            }
            // 显示器分辨率/缩放变了（换屏、改缩放）时把尺寸与位置夹回可视范围，
            // 否则恢复出来的分区会有一部分跑到屏幕外，看起来像「预设坏了」。
            let w = min(e.width, sw), h = min(e.height, sh)
            let x = min(max(0, e.x), max(0, sw - w))
            let y = min(max(0, e.y), max(0, sh - h))
            coords.append((id: e.id, x: x, y: y, w: w, h: h))
        }

        guard !coords.isEmpty else {
            let alert = NSAlert()
            alert.messageText = "「\(preset.name)」里没有可恢复的分区"
            alert.informativeText = "预设中的分区已被删除，或已被移到其他显示器。"
            alert.alertStyle = .warning
            alert.addButton(withTitle: "好")
            _ = runAlert(alert, on: target)
            return
        }
        if !missing.isEmpty {
            NSLog("[DeskIsle] 布局预设「%@」跳过 %d 个已不存在/已换屏的分区",
                  preset.name, missing.count)
        }
        applyPlacements(coords, on: target, alignMode: preset.alignMode)
    }

    func deleteLayoutPreset(_ preset: LayoutPreset) {
        // 按**稳定键**算当前运行时 ID 再删：预设里的 `screenID` 可能是上一次开机的数字，
        // 拿它当键去比会一条也删不掉（用户点了删除、列表纹丝不动）。
        let sid = preset.screenKey.flatMap { ScreenIdentity.displayID(forKey: $0) }
            ?? preset.screenID
        config.deleteLayoutPreset(named: preset.name, onScreen: sid)
        saveSoon(0.2)
    }

    // MARK: - 自动适应内容宽高

    /// 分区基准宽度：按设置（自适应均分 / 固定宽度）得出**指定屏幕**上的标准宽度。
    ///
    /// ⚠️ **宽度是「玻璃上物理毫米」的函数**：同一块屏换缩放档位时，点数会随
    /// 逻辑分辨率换算（1680 档 316 → 1920 档 ≈361），以保持物理毫米尽量不变。
    /// 调用方必须传「分区实际所在的屏」—— 绝不能传 `referenceScreen()`。
    ///
    /// - auto：物理毫米 → 设计档列宽 → 按当前逻辑宽换算
    /// - custom：用户设定的固定宽度（与屏幕无关，所有屏一致）
    func standardPartitionWidth(for screen: NSScreen? = nil) -> CGFloat {
        if config.partitionWidthMode == "custom" {
            return config.customPartitionWidth
        }
        let scr = screen ?? NSScreen.main ?? NSScreen.screens.first
        let columns = config.maxColumns
        // 物理毫米定设计档，再换算到当前逻辑分辨率（与已保存分区的 PhysicalGeometryScale 一致）。
        if let scr {
            let mm = CGDisplayScreenSize(scr.displayID)
            if let physical = PhysicalColumnWidth.standardWidth(
                physicalWidthMM: Double(mm.width),
                physicalHeightMM: Double(mm.height),
                columns: columns,
                currentLogicalWidth: Double(scr.frame.width)) {
                return CGFloat(physical)
            }
        }
        // 拿不到物理尺寸（虚拟屏 / EDID 缺失）才回退逻辑宽度。
        let logical = Double(scr?.frame.width ?? 0)
        if let preset = ScreenSizePresets.standardWidth(screenWidth: logical, columns: columns) {
            return CGFloat(preset)
        }
        return PartitionMetrics.autoColumnWidth(screenWidth: CGFloat(logical),
                                                columns: columns)
    }

    /// 回退用的默认宽度。
    ///
    /// ⚠️ 只用于「拿不到具体屏幕」的展示场景（如设置面板预览）。凡是会**写回配置**的路径
    /// （新建 / 自适应 / 重置宽度 / 排版对齐）都必须用带 `screen` 参数的 `standardPartitionWidth(for:)`，
    /// 否则宽度会随鼠标所在的屏漂移。
    var defaultPartitionWidth: CGFloat {
        standardPartitionWidth(for: NSScreen.main)
    }

    /// 每个屏幕各自的基准宽度（设置面板用来展示「多屏时每屏分别是多少」）。
    var perScreenStandardWidths: [(name: String, isMain: Bool, width: CGFloat)] {
        NSScreen.screens.enumerated().map { idx, scr in
            let isMain = (scr == NSScreen.main)
            let name = isMain ? "主屏" : "显示器 \(idx + 1)"
            return (name: name, isMain: isMain, width: standardPartitionWidth(for: scr))
        }
    }

    /// 「分区最小高度」的**实际生效值**：用户设定值再夹一层上限（屏幕可用高 - 60）。
    ///
    /// 只有下限没有上限时，填个 5000 就会让自适应结果 = 5000，窗口比屏幕还高，
    /// 而 `windowHeight` 的「屏幕可用高」那道夹取此时反而不起作用（两个下限取较大值）。
    func effectiveMinPartitionHeight(on screen: NSScreen? = nil) -> CGFloat {
        let scr = screen ?? referenceScreen()
        return PartitionMetrics.clampedUserMinHeight(config.minPartitionHeight,
                                                     visibleScreenHeight: scr.visibleFrame.height)
    }

    /// 设置面板写「分区最小高度」的唯一入口：夹到 `[140, 屏幕可用高 - 60]`。
    /// 与 `effectiveMinPartitionHeight` 同一套夹取口径 —— 否则会出现
    /// 「界面显示 5000、实际生效 990」这种对不上的情况。
    func setMinPartitionHeight(_ value: Int) {
        let scr = NSScreen.main ?? referenceScreen()
        let capped = PartitionMetrics.clampedUserMinHeight(CGFloat(value),
                                                           visibleScreenHeight: scr.visibleFrame.height)
        updateSetting("minPartitionHeight", value: Int(capped.rounded()))
    }

    /// 「分区默认高度」的**实际生效值**：同样夹一层上限（屏幕可用高 - 60）。
    ///
    /// ⚠️ 此前只有「最小高度」夹上限、默认高度不夹，于是填 5000 时
    /// 「最小高度 990 / 默认高度 5000」自相矛盾 —— 新建的分区照样比屏幕还高。
    /// 两个高度偏好必须共用 `clampedPartitionHeight` 这一条口径。
    func effectiveDefaultPartitionHeight(on screen: NSScreen? = nil) -> CGFloat {
        let scr = screen ?? referenceScreen()
        return PartitionMetrics.clampedPartitionHeight(config.defaultPartitionHeight,
                                                       visibleScreenHeight: scr.visibleFrame.height)
    }

    /// 设置面板写「分区默认高度」的唯一入口（与 `setMinPartitionHeight` 同口径）。
    func setDefaultPartitionHeight(_ value: Int) {
        let scr = NSScreen.main ?? referenceScreen()
        let capped = PartitionMetrics.clampedPartitionHeight(CGFloat(value),
                                                             visibleScreenHeight: scr.visibleFrame.height)
        updateSetting("defaultPartitionHeight", value: Int(capped.rounded()))
    }

}
