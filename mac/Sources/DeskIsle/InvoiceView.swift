import SwiftUI
import AppKit
import DeskIsleCore
import DeskIsleLayout

/// 发票分区：紧凑列表，一行一张。原件和完整字段在详情里改。
struct InvoiceView: View {
    let id: String
    @ObservedObject var config: Config
    @State private var query = ""
    @State private var isTargeted = false

    private var items: [[String: Any]] { config.invoices(of: id) }
    private var filter: String { config.str("invoiceFilter", of: id) ?? "all" }
    private var sortBy: String { config.str("invoiceSortBy", of: id) ?? "date" }
    private var sortOrder: String { config.str("invoiceSortOrder", of: id) ?? "desc" }
    private var visible: [[String: Any]] {
        InvoiceCatalog.visible(items, filter: filter, query: query, sortBy: sortBy, order: sortOrder)
    }
    private var monthlyTotal: Double { InvoiceCatalog.monthlyUnreimbursedTotal(items) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 10)).foregroundStyle(.tertiary)
                TextField("搜索抬头或金额", text: $query)
                    .textFieldStyle(.plain)
                    .noFocusRing()
                    .font(.system(size: 12))
                Button("导入") { AppDelegate.shared?.pickAndImportInvoices(id) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.accentColor)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            HStack(spacing: 4) {
                filterButton("全部", mode: "all")
                filterButton("未报销", mode: "unreimbursed")
                filterButton("已报销", mode: "reimbursed")
                Spacer()
                sortButton("日期", key: "date")
                sortButton("金额", key: "amount")
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 4)

            HStack {
                Text("本月未报销")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(InvoiceCatalog.formatAmount(monthlyTotal).isEmpty ? "¥0.00" : InvoiceCatalog.formatAmount(monthlyTotal))
                    .font(.system(size: 11, weight: .semibold))
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 4)

            Divider().opacity(0.5)

            if visible.isEmpty {
                Text(items.isEmpty ? "导入图片或 PDF 发票" : "没有符合筛选的发票")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(visible, id: \.invoiceID) { item in
                            InvoiceRow(partitionID: id, item: item, directory: config.str("folderPath", of: id) ?? "")
                        }
                    }
                }
            }
        }
        .background(isTargeted ? Color.accentColor.opacity(0.08) : Color.clear)
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            loadDroppedPaths(providers) { paths in
                AppDelegate.shared?.importInvoices(id, paths: paths)
            }
            return true
        }
    }

    private func filterButton(_ title: String, mode: String) -> some View {
        Button(title) { AppDelegate.shared?.setInvoiceFilter(id, mode) }
            .buttonStyle(.plain)
            .font(.system(size: 10, weight: filter == mode ? .semibold : .regular))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(filter == mode ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05)))
    }

    private func sortButton(_ title: String, key: String) -> some View {
        let active = sortBy == key
        let arrow = !active ? "" : (sortOrder == "desc" ? " ↓" : " ↑")
        return Button(title + arrow) { AppDelegate.shared?.toggleInvoiceSort(id, by: key) }
            .buttonStyle(.plain)
            .font(.system(size: 10, weight: active ? .semibold : .regular))
            .foregroundStyle(active ? Color.primary : Color.secondary)
    }
}

private extension Dictionary where Key == String, Value == Any {
    var invoiceID: String { (self["id"] as? String) ?? "" }
}

struct InvoiceRow: View {
    let partitionID: String
    let item: [String: Any]
    let directory: String

    private var fileName: String { (item["fileName"] as? String) ?? "" }
    private var title: String {
        InvoiceCatalog.displayTitle(title: item["title"] as? String, fileName: fileName)
    }
    private var amountText: String {
        let formatted = InvoiceCatalog.formatAmount(InvoiceCatalog.amountValue(item["amount"]))
        return formatted
    }
    private var dateText: String {
        let label = InvoiceCatalog.dateLabel(item["date"] as? String)
        let kind = (fileName as NSString).pathExtension.uppercased()
        if label.isEmpty { return kind }
        return kind.isEmpty ? label : "\(label) · \(kind)"
    }
    private var reimbursed: Bool { (item["reimbursed"] as? Bool) ?? false }
    private var path: String { InvoiceStore.storedPath(directory: directory, fileName: fileName) }

    var body: some View {
        HStack(spacing: 8) {
            thumbnail
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                    if reimbursed {
                        Text("已报")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.green.opacity(0.15)))
                    }
                }
                Text(dateText)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(amountText)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
            Button {
                AppDelegate.shared?.copyInvoiceFile(partitionID, invoiceID: (item["id"] as? String) ?? "")
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("复制这张发票文件")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture {
            guard let config = AppDelegate.shared?.config else { return }
            InvoiceDetailController.shared.show(partitionID: partitionID,
                                                invoiceID: (item["id"] as? String) ?? "",
                                                config: config)
        }
        .contextMenu {
            Button("打开详情") {
                InvoiceDetailController.shared.show(partitionID: partitionID,
                                                    invoiceID: (item["id"] as? String) ?? "",
                                                    config: AppDelegate.shared!.config)
            }
            Button("复制文件") {
                AppDelegate.shared?.copyInvoiceFile(partitionID, invoiceID: (item["id"] as? String) ?? "")
            }
        }
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let image = InvoiceRecognizer.thumbnail(filePath: path, side: 32) {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 32, height: 32)
                .clipped()
                .cornerRadius(4)
        } else {
            RoundedRectangle(cornerRadius: 4)
                .fill(Color.primary.opacity(0.08))
                .frame(width: 32, height: 32)
                .overlay(Text((fileName as NSString).pathExtension.uppercased()).font(.system(size: 8)))
        }
    }
}
