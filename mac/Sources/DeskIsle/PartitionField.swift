import SwiftUI

/// 分区内搜索/输入行的共用口径，以发票归档搜索行为准：
/// 无底框、左侧 10pt 图标、11pt 文字、左右 8pt。
/// 第二行和第三行同高。
enum PartitionFieldStyle {
    static let iconSize: CGFloat = 10
    static let fontSize: CGFloat = 11
    static let spacing: CGFloat = 6
    static let horizontalPadding: CGFloat = 8
    static let rowHeight: CGFloat = 20
}

/// 发票归档同款搜索行。映射文件夹在外层再接管焦点与 Esc。
struct PartitionSearchField: View {
    @Binding var text: String
    var prompt: String = "搜索"
    var onSubmit: (() -> Void)? = nil
    /// 有内容时显示清除图标，Esc 清空搜索。
    var clearsOnEscape: Bool = false
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: PartitionFieldStyle.spacing) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: PartitionFieldStyle.iconSize))
                .foregroundStyle(.tertiary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .noFocusRing()
                .font(.system(size: PartitionFieldStyle.fontSize))
                .focused($isFocused)
                .onSubmit { onSubmit?() }
                .onExitCommand {
                    guard clearsOnEscape else { return }
                    clearSearch()
                }
            if clearsOnEscape && !text.isEmpty {
                Button(action: clearSearch) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: PartitionFieldStyle.iconSize))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("清除搜索（Esc）")
            }
        }
    }

    private func clearSearch() {
        text = ""
        isFocused = false
    }
}
