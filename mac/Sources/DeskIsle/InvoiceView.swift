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
    private var unreimbursedVisible: [[String: Any]] {
        visible.filter { !InvoiceCatalog.isReimbursed($0) }
    }
    private var reimbursedVisible: [[String: Any]] {
        visible.filter { InvoiceCatalog.isReimbursed($0) }
    }
    private var groupsReimbursed: Bool { filter == "all" }
    private var isReimbursedExpanded: Bool {
        config.bool("isReimbursedExpanded", of: id)
    }
    private var hasReimbursed: Bool {
        items.contains { InvoiceCatalog.isReimbursed($0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            PartitionSearchField(text: $query, clearsOnEscape: true)
                .padding(.horizontal, PartitionFieldStyle.horizontalPadding)
                .frame(height: PartitionMetrics.chromeRowHeight)

            Divider().opacity(0.5)

            HStack(spacing: 6) {
                filterButton("全部", mode: "all")
                filterButton("未报销", mode: "unreimbursed")
                filterButton("已报销", mode: "reimbursed")
                Spacer(minLength: 0)
                sortButton("日期", key: "date")
                    .frame(width: PartitionMetrics.invoiceDateColumnWidth, alignment: .trailing)
                sortButton("金额", key: "amount")
                    .frame(width: PartitionMetrics.invoiceAmountColumnWidth, alignment: .trailing)
                Group {
                    if hasReimbursed {
                        Button {
                            AppDelegate.shared?.confirmDeleteReimbursedInvoices(id)
                        } label: {
                            Image(systemName: "checkmark.circle.badge.xmark")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("删除已报销发票")
                    } else {
                        Color.clear
                    }
                }
                .frame(width: PartitionMetrics.invoiceActionColumnWidth)
            }
            .padding(.horizontal, 8)
            .frame(height: PartitionMetrics.chromeRowHeight)

            Divider().opacity(0.5)
            Color.clear.frame(height: PartitionMetrics.chromeSecondRowGap)

            if visible.isEmpty {
                invoiceEmptyState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if groupsReimbursed {
                            ForEach(unreimbursedVisible, id: \.invoiceRowKey) { item in
                                InvoiceRow(partitionID: id, item: item, reimbursed: false)
                            }
                            if !reimbursedVisible.isEmpty {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.16)) {
                                        AppDelegate.shared?.updatePartition(
                                            id, key: "isReimbursedExpanded", value: !isReimbursedExpanded)
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: isReimbursedExpanded ? "chevron.down" : "chevron.right")
                                            .font(.system(size: 9, weight: .bold))
                                            .frame(width: 14, height: 14, alignment: .center)
                                        Text("已报销 (\(reimbursedVisible.count))")
                                            .font(.system(size: 11, weight: .medium))
                                        Spacer()
                                    }
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 8)
                                    .frame(height: PartitionMetrics.invoiceReimbursedHeaderHeight)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if isReimbursedExpanded {
                                    ForEach(reimbursedVisible, id: \.invoiceRowKey) { item in
                                        InvoiceRow(partitionID: id, item: item, reimbursed: true)
                                    }
                                }
                            }
                        } else {
                            ForEach(visible, id: \.invoiceRowKey) { item in
                                InvoiceRow(partitionID: id, item: item,
                                           reimbursed: InvoiceCatalog.isReimbursed(item))
                            }
                        }
                    }
                }
                .contextMenu { invoiceContextMenu }
            }
        }
        .padding(.bottom, PartitionMetrics.contentInset)
        .background(isTargeted ? Color.accentColor.opacity(0.08) : Color.clear)
        .contextMenu { invoiceContextMenu }
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            loadDroppedPaths(providers) { paths in
                AppDelegate.shared?.importInvoices(id, paths: paths)
            }
            return true
        }
    }

    @ViewBuilder
    private var invoiceEmptyState: some View {
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 26))
                    .foregroundStyle(.secondary)
                Text("未找到与“\(query)”匹配的发票")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                Button("清除搜索（Esc）") {
                    query = ""
                }
                .font(.system(size: 11))
                .buttonStyle(.link)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 8)
        } else {
            Text(items.isEmpty ? "拖入图片或 PDF 发票" : "没有符合筛选的发票")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var invoiceContextMenu: some View {
        if hasReimbursed {
            Button("删除已报销发票") {
                AppDelegate.shared?.confirmDeleteReimbursedInvoices(id)
            }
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
    var invoiceRowKey: String {
        invoiceID + (InvoiceCatalog.isReimbursed(self) ? "-1" : "-0")
    }
}

struct InvoiceRow: View {
    let partitionID: String
    let item: [String: Any]
    let reimbursed: Bool
    @State private var hovering = false

    private var fileName: String { (item["fileName"] as? String) ?? "" }
    private var title: String {
        InvoiceCatalog.displayTitle(title: item["title"] as? String, fileName: fileName)
    }
    private var amountText: String {
        InvoiceCatalog.formatAmount(InvoiceCatalog.amountValue(item["amount"]))
    }
    private var dateText: String {
        InvoiceCatalog.dateLabel(item["date"] as? String)
    }
    private var invoiceID: String { (item["id"] as? String) ?? "" }

    var body: some View {
        HStack(spacing: 6) {
            Button {
                AppDelegate.shared?.setInvoiceReimbursed(partitionID,
                                                         invoiceID: invoiceID,
                                                         reimbursed: !reimbursed)
            } label: {
                Image(systemName: reimbursed ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundStyle(reimbursed ? Color.green : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(reimbursed ? "取消报销" : "标记为已报销")

            Text(title)
                .font(.system(size: 12, weight: .medium))
                .strikethrough(reimbursed)
                .foregroundStyle(reimbursed ? Color.secondary : Color.primary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(dateText)
                .font(.system(size: 10))
                .strikethrough(reimbursed)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: PartitionMetrics.invoiceDateColumnWidth, alignment: .trailing)
            Text(amountText)
                .font(.system(size: 12, weight: .semibold))
                .strikethrough(reimbursed)
                .foregroundStyle(reimbursed ? Color.secondary : Color.primary)
                .lineLimit(1)
                .frame(width: PartitionMetrics.invoiceAmountColumnWidth, alignment: .trailing)
            Button {
                AppDelegate.shared?.copyInvoiceFile(partitionID, invoiceID: invoiceID)
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("复制这张发票文件")
            .frame(width: PartitionMetrics.invoiceActionColumnWidth)
            if hovering {
                Button {
                    AppDelegate.shared?.confirmDeleteInvoice(partitionID, invoiceID: invoiceID)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("删除这张发票")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: PartitionMetrics.invoiceRowHeight)
        .contentShape(Rectangle())
        .onTapGesture {
            guard let config = AppDelegate.shared?.config else { return }
            InvoiceDetailController.shared.show(partitionID: partitionID,
                                                invoiceID: invoiceID,
                                                config: config)
        }
        .onHover { hovering = $0 }
        .contextMenu {
            if AppDelegate.shared?.config.invoices(of: partitionID).contains(where: { InvoiceCatalog.isReimbursed($0) }) == true {
                Button("删除已报销发票") {
                    AppDelegate.shared?.confirmDeleteReimbursedInvoices(partitionID)
                }
            }
        }
    }
}
