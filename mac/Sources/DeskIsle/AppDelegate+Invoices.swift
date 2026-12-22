import AppKit
import DeskIsleCore

extension AppDelegate {
    var appSupportDirectory: URL { config.url.deletingLastPathComponent() }

    func ensureInvoiceDirectory(for id: String) -> String {
        if let existing = config.str("folderPath", of: id), !existing.isEmpty {
            try? FileManager.default.createDirectory(atPath: existing, withIntermediateDirectories: true)
            return existing
        }
        let dir = (try? InvoiceStore.createZoneDirectory(appSupport: appSupportDirectory, partitionID: id))
            ?? InvoiceStore.zoneDirectory(appSupport: appSupportDirectory, partitionID: id)
        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == id }) else { return }
            parts[i]["folderPath"] = dir.path
            raw["partitions"] = parts
        }
        return dir.path
    }

    func pickAndImportInvoices(_ id: String) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedFileTypes = Array(InvoiceCatalog.allowedExtensions)
        panel.prompt = "导入"
        guard panel.runModal() == .OK else { return }
        importInvoices(id, paths: panel.urls.map(\.path))
    }

    func importInvoices(_ id: String, paths: [String]) {
        if blockedByLock(id, action: "导入发票") { return }
        let directory = ensureInvoiceDirectory(for: id)
        var imported = 0
        var duplicates: [String] = []
        var skipped = 0
        for path in paths {
            let existing = config.invoices(of: id)
            switch InvoiceStore.importFile(from: path, into: URL(fileURLWithPath: directory), existing: existing) {
            case .imported(let fileName, let hash):
                let record: [String: Any] = [
                    "id": UUID().uuidString,
                    "fileName": fileName,
                    "contentHash": hash,
                    "invoiceNumber": "",
                    "title": "",
                    "date": "",
                    "reimbursed": false,
                    "recognitionDraft": false
                ]
                appendInvoice(id, record)
                imported += 1
                recognizeInvoice(partitionID: id, invoiceID: record["id"] as! String,
                                 filePath: InvoiceStore.storedPath(directory: directory, fileName: fileName))
            case .duplicate:
                duplicates.append((path as NSString).lastPathComponent)
            case .unsupported, .failed:
                skipped += 1
            }
        }
        if !duplicates.isEmpty {
            let names = duplicates.prefix(3).joined(separator: "、")
            let extra = duplicates.count > 3 ? " 等" : ""
            Toast.shared.show("这张发票已经导入过", detail: names + extra, icon: "exclamationmark.triangle.fill")
        } else if imported > 0 {
            Toast.shared.show("已导入 \(imported) 张发票", icon: "tray.and.arrow.down.fill")
        } else if skipped > 0 {
            Toast.shared.show("没有可导入的发票", detail: "请选择图片或 PDF", icon: "exclamationmark.triangle.fill")
        }
        saveSoon(0.2)
        autoFitHeight(id)
    }

    func appendInvoice(_ id: String, _ record: [String: Any]) {
        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == id }) else { return }
            var list = parts[i]["invoices"] as? [[String: Any]] ?? []
            list.append(record)
            parts[i]["invoices"] = list
            raw["partitions"] = parts
        }
    }

    func recognizeInvoice(partitionID: String, invoiceID: String, filePath: String) {
        let directory = ensureInvoiceDirectory(for: partitionID)
        let existing = config.invoices(of: partitionID)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let filled = Self.missingInvoiceNumbers(in: existing, directory: directory, excludingID: invoiceID)
            let draft = InvoiceRecognizer.recognize(filePath: filePath)
            DispatchQueue.main.async {
                self?.applyFilledInvoiceNumbers(partitionID: partitionID, filled: filled)
                self?.applyRecognitionDraft(partitionID: partitionID, invoiceID: invoiceID, draft: draft)
            }
        }
    }

    static func missingInvoiceNumbers(in items: [[String: Any]], directory: String,
                                      excludingID: String) -> [String: String] {
        var filled: [String: String] = [:]
        for item in items {
            guard let id = item["id"] as? String, id != excludingID else { continue }
            let current = InvoiceFields.normalizeNumber((item["invoiceNumber"] as? String) ?? "")
            if !current.isEmpty { continue }
            guard let fileName = item["fileName"] as? String else { continue }
            let path = InvoiceStore.storedPath(directory: directory, fileName: fileName)
            let number = InvoiceRecognizer.recognize(filePath: path).number
            if !number.isEmpty { filled[id] = number }
        }
        return filled
    }

    func applyFilledInvoiceNumbers(partitionID: String, filled: [String: String]) {
        guard !filled.isEmpty else { return }
        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == partitionID }) else { return }
            var list = parts[i]["invoices"] as? [[String: Any]] ?? []
            for j in list.indices {
                guard let id = list[j]["id"] as? String, let number = filled[id] else { continue }
                if (list[j]["invoiceNumber"] as? String ?? "").isEmpty {
                    list[j]["invoiceNumber"] = number
                }
            }
            parts[i]["invoices"] = list
            raw["partitions"] = parts
        }
    }

    func applyRecognitionDraft(partitionID: String, invoiceID: String, draft: InvoiceFields.Draft) {
        let directory = ensureInvoiceDirectory(for: partitionID)
        var discardedFileName: String?
        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == partitionID }) else { return }
            var list = parts[i]["invoices"] as? [[String: Any]] ?? []
            guard let j = list.firstIndex(where: { ($0["id"] as? String) == invoiceID }) else { return }
            if !draft.number.isEmpty,
               InvoiceCatalog.duplicate(ofNumber: draft.number, in: list, excludingID: invoiceID) != nil {
                discardedFileName = list[j]["fileName"] as? String
                list.remove(at: j)
                parts[i]["invoices"] = list
                raw["partitions"] = parts
                return
            }
            // 用户已经手改过的字段不覆盖。
            if (list[j]["title"] as? String ?? "").isEmpty, !draft.title.isEmpty {
                list[j]["title"] = draft.title
            }
            if list[j]["amount"] == nil, let amount = draft.amount {
                list[j]["amount"] = amount
            }
            if (list[j]["date"] as? String ?? "").isEmpty, !draft.date.isEmpty {
                list[j]["date"] = draft.date
            }
            if (list[j]["invoiceNumber"] as? String ?? "").isEmpty, !draft.number.isEmpty {
                list[j]["invoiceNumber"] = draft.number
            }
            if !draft.isEmpty { list[j]["recognitionDraft"] = true }
            parts[i]["invoices"] = list
            raw["partitions"] = parts
        }
        if let discardedFileName {
            InvoiceStore.deleteStoredFile(directory: directory, fileName: discardedFileName,
                                          appSupport: appSupportDirectory)
            Toast.shared.show("这张发票已经导入过", detail: discardedFileName, icon: "exclamationmark.triangle.fill")
            autoFitHeight(partitionID)
        }
        saveSoon(0.2)
    }

    func updateInvoice(_ partitionID: String, invoiceID: String, title: String, amountText: String,
                       date: String, reimbursed: Bool) {
        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == partitionID }) else { return }
            var list = parts[i]["invoices"] as? [[String: Any]] ?? []
            guard let j = list.firstIndex(where: { ($0["id"] as? String) == invoiceID }) else { return }
            list[j]["title"] = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedAmount = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "¥", with: "")
                .replacingOccurrences(of: "￥", with: "")
                .replacingOccurrences(of: ",", with: "")
            if trimmedAmount.isEmpty {
                list[j].removeValue(forKey: "amount")
            } else if let value = InvoiceFields.parseAmount(trimmedAmount) {
                list[j]["amount"] = value
            }
            let trimmedDate = date.trimmingCharacters(in: .whitespacesAndNewlines)
            list[j]["date"] = InvoiceFields.parseDate(trimmedDate) ?? trimmedDate
            list[j]["reimbursed"] = reimbursed
            list[j]["recognitionDraft"] = false
            parts[i]["invoices"] = list
            raw["partitions"] = parts
        }
        saveSoon(0.2)
    }

    func copyInvoiceFile(_ partitionID: String, invoiceID: String) {
        guard let item = config.invoices(of: partitionID).first(where: { ($0["id"] as? String) == invoiceID }),
              let fileName = item["fileName"] as? String else { return }
        let directory = ensureInvoiceDirectory(for: partitionID)
        let path = InvoiceStore.storedPath(directory: directory, fileName: fileName)
        guard FileManager.default.fileExists(atPath: path) else {
            Toast.shared.show("找不到这张发票的文件", icon: "exclamationmark.triangle.fill")
            return
        }
        FileClipboard.shared.copy([path])
        Toast.shared.show("已复制发票文件", icon: "doc.on.doc")
    }

    func setInvoiceFilter(_ id: String, _ mode: String) {
        updatePartition(id, key: "invoiceFilter", value: mode)
    }

    func toggleInvoiceSort(_ id: String, by sortBy: String) {
        let currentBy = config.str("invoiceSortBy", of: id) ?? "date"
        let currentOrder = config.str("invoiceSortOrder", of: id) ?? "desc"
        if currentBy == sortBy {
            updatePartition(id, key: "invoiceSortOrder", value: currentOrder == "desc" ? "asc" : "desc")
        } else {
            config.updateUI { raw in
                guard var parts = raw["partitions"] as? [[String: Any]],
                      let i = parts.firstIndex(where: { ($0["id"] as? String) == id }) else { return }
                parts[i]["invoiceSortBy"] = sortBy
                parts[i]["invoiceSortOrder"] = "desc"
                raw["partitions"] = parts
            }
            saveSoon(0.2)
        }
    }
}
