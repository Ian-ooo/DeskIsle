import SwiftUI
import AppKit
import DeskIsleLayout   // PartitionLook：分区外观的默认/值域/模糊档位（三端同口径）
import DeskIsleCore     // PasscodeHash：读取分区密码哈希是否合法

// MARK: - 新建分区

struct NewPartitionView: View {
    let onSelectFolder: () -> String?
    let onCreate: (_ type: String, _ folderPath: String?, _ title: String?, _ extensions: [String]) -> Void
    let onClose: () -> Void

    @State private var selectedType = "portal"
    @State private var folderPath = ""
    @State private var customTitle = "映射文件夹"

    private let types: [(key: String, icon: String, label: String, emoji: String, color: Color)] = [
        ("portal", "folder.fill", "映射文件夹", "📁 ", .blue),
        ("todo", "checkmark.circle.fill", "待办清单", "✅ ", .green),
        ("notes", "note.text", "随手便签", "📝 ", .orange),
        ("invoice", "doc.text.fill", "发票归档", "🧾 ", .pink)
    ]

    private var currentTypeInfo: (key: String, icon: String, label: String, emoji: String, color: Color) {
        types.first(where: { $0.key == selectedType }) ?? types[0]
    }

    private var needsFolder: Bool { selectedType == "portal" }
    private var showsArchivePath: Bool { selectedType == "invoice" }

    var body: some View {
        VStack(spacing: 16) {
            ModernModalHeader(
                icon: "sparkles.rectangle.stack.fill",
                iconColor: .accentColor,
                title: "新建桌面浮岛分区"
            )

            // 1. 类型选择卡片
            VStack(alignment: .leading, spacing: 6) {
                SectionHeader(title: "分区形态")
                HStack(spacing: 6) {
                    ForEach(types, id: \.key) { t in
                        let isSelected = selectedType == t.key
                        Button {
                            let oldLabel = currentTypeInfo.label
                            selectedType = t.key
                            folderPath = ""
                            if customTitle.isEmpty || customTitle == oldLabel {
                                customTitle = t.label
                            }
                        } label: {
                            VStack(spacing: 4) {
                                ZStack {
                                    Circle()
                                        .fill(t.color.opacity(isSelected ? 0.25 : 0.12))
                                        .frame(width: 26, height: 26)
                                    Image(systemName: t.icon)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(t.color)
                                }
                                Text(t.label)
                                    .font(.system(size: 10, weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(isSelected ? Color.accentColor.opacity(0.12) : Color(nsColor: .controlBackgroundColor).opacity(0.5))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.06),
                                                  lineWidth: isSelected ? 1.5 : 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // 2. 基本信息卡片
            VStack(alignment: .leading, spacing: 6) {
                SectionHeader(title: "基础配置")
                FormCard {
                    let isTitleEmpty = customTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    FormRow(icon: "pencil.line", iconColor: .blue, title: "分区名称") {
                        VStack(alignment: .trailing, spacing: 3) {
                            HStack(spacing: 5) {
                                Text(currentTypeInfo.emoji)
                                    .font(.system(size: 13))
                                TextField(currentTypeInfo.label, text: Binding(
                                    get: { customTitle },
                                    set: { customTitle = String($0.prefix(10)) }
                                ))
                                .textFieldStyle(.plain)
                                .font(.system(size: FieldStyle.fontSize))
                            }
                            .padding(.horizontal, FieldStyle.paddingH)
                            .padding(.vertical, FieldStyle.paddingV)
                            .frame(width: 170)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color(nsColor: .controlBackgroundColor))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(isTitleEmpty ? Color.red.opacity(0.85) : Color.primary.opacity(0.12), lineWidth: 1)
                            )

                            if isTitleEmpty {
                                Text("名称不允许为空")
                                    .font(.system(size: AppType.meta))
                                    .foregroundStyle(.red)
                            }
                        }
                    }

                    if needsFolder {
                        Divider().opacity(0.4).padding(.leading, 54)
                        FormRow(icon: "folder", iconColor: .indigo,
                                title: "映射文件夹",
                                subtitle: folderPath.isEmpty ? "尚未选择路径" : (folderPath as NSString).lastPathComponent) {
                            Button {
                                if let p = onSelectFolder() { folderPath = p }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "folder.badge.plus")
                                    Text("选择文件夹")
                                }
                                .font(.system(size: AppType.hint, weight: .medium))
                                .frame(minWidth: 92)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        // 快捷路径选择胶囊
                        HStack(spacing: 6) {
                            Text("快捷路径:")
                                .font(.system(size: AppType.meta))
                                .foregroundStyle(.tertiary)
                            let home = FileManager.default.homeDirectoryForCurrentUser.path
                            ForEach([("桌面", "desktopcomputer", home + "/Desktop"),
                                     ("下载", "arrow.down.circle", home + "/Downloads"),
                                     ("文稿", "doc.text", home + "/Documents")], id: \.2) { d in
                                Button {
                                    folderPath = d.2
                                } label: {
                                    HStack(spacing: 3) {
                                        Image(systemName: d.1).font(.system(size: 9))
                                        Text(d.0).font(.system(size: AppType.meta))
                                    }
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2.5)
                                    .background(
                                        Capsule()
                                            .fill(folderPath == d.2 ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.05))
                                    )
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(folderPath == d.2 ? Color.accentColor.opacity(0.5) : Color.clear, lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.bottom, 8)
                    }

                    if showsArchivePath {
                        Divider().opacity(0.4).padding(.leading, 54)
                        FormRow(icon: "folder", iconColor: .pink,
                                title: "归档位置",
                                subtitle: folderPath.isEmpty ? "未选择时使用应用默认目录" : (folderPath as NSString).lastPathComponent) {
                            Button {
                                if let p = onSelectFolder() { folderPath = p }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "folder.badge.plus")
                                    Text("选择文件夹")
                                }
                                .font(.system(size: AppType.hint, weight: .medium))
                                .frame(minWidth: 92)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
            }

            Spacer(minLength: 0)

            // 4. 底部操作栏
            HStack {
                Spacer()
                Button("取消") { onClose() }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .keyboardShortcut(.cancelAction)

                let isTitleEmpty = customTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let isFolderMissing = needsFolder && folderPath.isEmpty

                Button("创建分区") {
                    let clean = customTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !clean.isEmpty else { return }
                    let finalTitle = currentTypeInfo.emoji + String(clean.prefix(10))
                    onCreate(selectedType,
                             (needsFolder || showsArchivePath) ? (folderPath.isEmpty ? nil : folderPath) : nil,
                             finalTitle,
                             [])
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .keyboardShortcut(.defaultAction)
                .disabled(isFolderMissing || isTitleEmpty)
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: ModalPanelSize.width)
        .noFocusRing()
    }
}
