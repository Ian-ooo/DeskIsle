import SwiftUI
import AppKit
import PDFKit
import DeskIsleCore

/// 发票详情：原件预览 + 可改的发票号码、抬头、金额、日期、报销标记。
final class InvoiceDetailController {
    static let shared = InvoiceDetailController()
    private var panel: NSPanel?

    func show(partitionID: String, invoiceID: String, config: Config) {
        panel?.close()
        let view = InvoiceDetailView(partitionID: partitionID, invoiceID: invoiceID, config: config) { [weak self] in
            self?.panel?.close()
            self?.panel = nil
        }
        let hosting = NSHostingView(rootView: view)
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: 470),
                            styleMask: [.titled, .closable, .fullSizeContentView],
                            backing: .buffered, defer: false)
        panel.title = "发票详情"
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.contentView = hosting
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.panel = panel
    }

    func closeIfShowing(invoiceID: String) {
        panel?.close()
        panel = nil
    }
}

struct InvoiceDetailView: View {
    let partitionID: String
    let invoiceID: String
    @ObservedObject var config: Config
    let onClose: () -> Void

    @State private var invoiceNumber = ""
    @State private var title = ""
    @State private var amount = ""
    @State private var date = ""
    @State private var reimbursed = false
    @State private var draft = false

    private var item: [String: Any]? {
        config.invoices(of: partitionID).first { ($0["id"] as? String) == invoiceID }
    }

    private var filePath: String {
        let dir = config.str("folderPath", of: partitionID) ?? ""
        let name = (item?["fileName"] as? String) ?? ""
        return InvoiceStore.storedPath(directory: dir, fileName: name)
    }

    var body: some View {
        HStack(spacing: 16) {
            preview
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            form
                .frame(width: 260)
        }
        .padding(16)
        .frame(minWidth: 640, minHeight: 470)
        .onAppear(perform: load)
    }

    @ViewBuilder
    private var preview: some View {
        let ext = (filePath as NSString).pathExtension.lowercased()
        if ext == "pdf", let doc = PDFDocument(url: URL(fileURLWithPath: filePath)) {
            PDFKitView(document: doc)
        } else if let image = NSImage(contentsOfFile: filePath) {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
        } else {
            Text((item?["fileName"] as? String) ?? "找不到原件")
                .foregroundStyle(.secondary)
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("发票详情")
                .font(.system(size: 15, weight: .semibold))
            Text("识别结果是草稿，发票号码、抬头、金额和日期都可以改，对不上就手填。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            field("发票号码", text: $invoiceNumber)
            field("抬头", text: $title)
            field("金额", text: $amount)
            field("日期", text: $date)
            Toggle("已报销", isOn: $reimbursed)
            Text((filePath as NSString).lastPathComponent)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
            Spacer()
            HStack {
                Button("复制文件") {
                    AppDelegate.shared?.copyInvoiceFile(partitionID, invoiceID: invoiceID)
                }
                Button("删除") {
                    AppDelegate.shared?.confirmDeleteInvoice(partitionID, invoiceID: invoiceID)
                }
                Spacer()
                Button("取消", action: onClose)
                Button("保存") {
                    let saved = AppDelegate.shared?.updateInvoice(partitionID, invoiceID: invoiceID,
                                                                  invoiceNumber: invoiceNumber,
                                                                  title: title, amountText: amount,
                                                                  date: date, reimbursed: reimbursed) ?? false
                    if saved { onClose() }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func field(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
                if draft {
                    Text("草稿")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.orange)
                }
            }
            TextField(label, text: text)
                .textFieldStyle(.roundedBorder)
        }
    }

    private func load() {
        guard let item else { return }
        invoiceNumber = (item["invoiceNumber"] as? String) ?? ""
        title = (item["title"] as? String) ?? ""
        if let value = InvoiceCatalog.amountValue(item["amount"]) {
            amount = String(format: "%.2f", value)
        } else {
            amount = ""
        }
        date = (item["date"] as? String) ?? ""
        reimbursed = InvoiceCatalog.isReimbursed(item)
        draft = (item["recognitionDraft"] as? Bool) ?? false
    }
}

struct PDFKitView: NSViewRepresentable {
    let document: PDFDocument
    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.document = document
        return view
    }
    func updateNSView(_ nsView: PDFView, context: Context) {
        nsView.document = document
    }
}
