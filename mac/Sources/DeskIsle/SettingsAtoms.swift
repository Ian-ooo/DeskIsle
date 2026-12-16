import SwiftUI
import AppKit
import DeskIsleLayout   // PartitionLook：分区外观的默认/值域/模糊档位（三端同口径）
import DeskIsleCore     // PasscodeHash：读取分区密码哈希是否合法

// MARK: - 模态面板统一尺寸

/// 「新建分区」与「全局设置（偏好设置）」两个面板统一使用的宽高。
///
/// 此前两者不一致（新建分区 420×580、全局设置 440×560），同一入口下的面板大小不一，
/// 切换时会有明显的尺寸跳变。这里收敛为**唯一常量**，窗口与内容两侧都从它取值，
/// 避免以后再各自漂移。
enum ModalPanelSize {
    static let width: CGFloat = 460
    static let height: CGFloat = 620
    /// 面板内容区宽度（左右各 20pt 内边距）。
    /// ⚠️ 分区设置的内容必须由这个常量**钉死宽度**，不能用 `maxWidth: .infinity`：
    /// 子视图（未定宽的分段控件、滑杆行）理想宽度会到 430pt，把 ScrollView 从 460pt
    /// 撑到 470pt、左右各溢出 5pt，右侧滚动条被窗口裁掉一半（看起来只有 4pt，全局是 7pt）。
    /// 全局设置里每个分段控件本身有 `.frame(width:)`，所以从未踩到这个坑。
    static let contentWidth: CGFloat = width - 40
}

// MARK: - 基础视觉原子组件

/// 现代 macOS 风格的分组卡片容器
struct FormCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) {
            content
        }
        // ⚠️ 必须钉死卡片自身宽度：FormRow 里的 Spacer(minLength: 8) 只在父级给出
        // 确定宽度时才会吸收剩余空间、把右侧控件推到统一右端。否则每行理想宽度 =
        // 图标 + 标题宽 + 8 + 控件宽，标题最宽的那行（外观块的「不透明度」4 字）会把
        // 整个卡片撑宽 10pt、右边缘越过内容区贴近面板边，与其它卡片的右边缘不齐。
        .frame(width: ModalPanelSize.contentWidth, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.65))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }
}

/// 现代 macOS 设置项行组件
struct FormRow<Content: View>: View {
    let icon: String
    let iconColor: Color
    let title: String
    var subtitle: String? = nil
    /// 同一组的第二行不重复画图标，仍占同样宽度，标题才能和上一行对齐。
    var showsIcon: Bool = true
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(iconColor.opacity(showsIcon ? 0.15 : 0))
                    .frame(width: 28, height: 28)
                if showsIcon {
                    Image(systemName: icon)
                        .font(.system(size: AppType.rowTitle, weight: .semibold))
                        .foregroundStyle(iconColor)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: AppType.rowTitle, weight: .medium))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: true, vertical: false)
                    .lineLimit(1)
                if let sub = subtitle {
                    Text(sub)
                        .font(.system(size: AppType.hint))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            content
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// 分组大标题
struct SectionHeader: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.system(size: AppType.hint, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.leading, 4)
    }
}

/// 设置面板「功能块」：小标题 + 卡片区域的标准组合。
/// 统一封装以保证各块标题与区域的间距、对齐、层级完全一致 ——
/// 曾经各块自行写 `VStack { SectionHeader; FormCard }`，导致内边距漏加在某一块上、
/// 出现「只有最后一块有左右边距」的错位。
struct SettingsBlock<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(title: title)
            FormCard { content }
        }
    }
}

/// 外观卡片右侧控件的统一宽度：颜色行（9 色板 + hex 框）与宽高行共用，
/// 保证同一块里选项右端落在同一列。改这里两端都要跟着改（Windows 同名字段）。
enum AppearanceLayout {
    static let controlWidth: CGFloat = 278
}

/// 分区外观的**取色行**：一块当前色预览 + 十六进制输入框 + 常用色板。
///
/// 为什么两个入口都要有：色板解决「随便来个顺眼的」（80% 场景），
/// hex 框解决「和另一个分区完全同色」—— 后者没有精确入口就只能靠记。
struct ColorStyleRow: View {
    let title: String
    @Binding var value: String
    /// 值为空时色板的预览色（正文色允许「跟随系统」，此时不能画成黑色误导用户）。
    var fallbackPreview: String = "#cccccc"
    /// 空值时输入框的占位文案。
    var placeholder: String = "#RRGGBB"

    /// 三端共享的常用色板（顺序一致，见 `PartitionLook.palette`）。
    private static let palette = PartitionLook.palette

    private var trimmed: String { value.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        FormRow(icon: "paintpalette.fill",
                iconColor: trimmed.isEmpty ? Color.secondary : Color(hex: trimmed),
                title: title) {
            HStack(spacing: 4) {
                HStack(spacing: 4) {
                    ForEach(Self.palette, id: \.self) { hex in
                        Button {
                            value = hex
                        } label: {
                            Circle()
                                .fill(Color(hex: hex))
                                .frame(width: 14, height: 14)
                                .overlay(Circle()
                                    .strokeBorder(Color.primary.opacity(0.25), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .help(hex)
                    }
                }

                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(trimmed.isEmpty
                          ? Color(hex: fallbackPreview).opacity(0.35)
                          : Color(hex: trimmed))
                    .frame(width: 26, height: 18)
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.18), lineWidth: 1))

                TextField(placeholder, text: $value)
                    .quietTextField()
                    .frame(width: 86)
            }
            .frame(width: AppearanceLayout.controlWidth, alignment: .leading)
        }
    }
}

/// 顶端美学 Header
struct ModernModalHeader: View {
    let icon: String
    let iconColor: Color
    let title: String
    var subtitle: String? = nil
    var onClose: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(LinearGradient(colors: [iconColor.opacity(0.28), iconColor.opacity(0.12)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 36, height: 36)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(iconColor.opacity(0.35), lineWidth: 1)
                    )
                Image(systemName: icon)
                    .font(.system(size: AppType.modalIcon, weight: .semibold))
                    .foregroundStyle(iconColor)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: AppType.modalTitle, weight: .semibold))
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: AppType.hint))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if let onClose {
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary.opacity(0.7))
                }
                .buttonStyle(.plain)
                .help("关闭 (Esc)")
            }
        }
        .padding(.horizontal, 2)
        .padding(.bottom, 2)
    }
}

extension Color {
    init(hex: String) {
        let s = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        let r = Double((v >> 16) & 0xFF) / 255
        let g = Double((v >> 8) & 0xFF) / 255
        let b = Double(v & 0xFF) / 255
        self.init(red: r, green: g, blue: b)
    }
}
