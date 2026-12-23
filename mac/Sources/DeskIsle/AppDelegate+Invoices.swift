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

    func importInvoices(_ id: String, paths: [String]) {
        if blockedByLock(id, action: "导入发票") { return }
        let directory = ensureInvoiceDirectory(for: id)
        var imported = 0
        var duplicates: [String] = []
        var skipped = 0
        for path in paths {
            let existing = config.invoices(of: id)
            switch InvoiceStore.importFile(from: path, into: URL(fileURLWithPath: directory), existing: existing,
                                           appSupport: appSupportDirectory) {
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
            Toast.shared.show("已归档 \(imported) 张发票", icon: "tray.and.arrow.down.fill")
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

    @discardableResult
    func updateInvoice(_ partitionID: String, invoiceID: String, invoiceNumber: String, title: String,
                       amountText: String, date: String, reimbursed: Bool) -> Bool {
        let number = InvoiceFields.normalizeNumber(invoiceNumber)
        let existing = config.invoices(of: partitionID)
        if InvoiceCatalog.duplicate(ofNumber: number, in: existing, excludingID: invoiceID) != nil {
            Toast.shared.show("这个发票号码已经存在", icon: "exclamationmark.triangle.fill")
            return false
        }
        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == partitionID }) else { return }
            var list = parts[i]["invoices"] as? [[String: Any]] ?? []
            guard let j = list.firstIndex(where: { ($0["id"] as? String) == invoiceID }) else { return }
            list[j]["invoiceNumber"] = number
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
        return true
    }

    func setInvoiceReimbursed(_ partitionID: String, invoiceID: String, reimbursed: Bool) {
        if blockedByLock(partitionID, action: reimbursed ? "标记报销" : "取消报销") { return }
        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == partitionID }) else { return }
            var list = parts[i]["invoices"] as? [[String: Any]] ?? []
            guard let j = list.firstIndex(where: { ($0["id"] as? String) == invoiceID }) else { return }
            list[j]["reimbursed"] = reimbursed
            parts[i]["invoices"] = list
            raw["partitions"] = parts
        }
        saveSoon(0.2)
        autoFitHeight(partitionID)
    }

    func confirmDeleteInvoice(_ partitionID: String, invoiceID: String) {
        if blockedByLock(partitionID, action: "删除发票") { return }
        guard let item = config.invoices(of: partitionID).first(where: { ($0["id"] as? String) == invoiceID }) else { return }
        let name = InvoiceCatalog.displayTitle(title: item["title"] as? String,
                                               fileName: (item["fileName"] as? String) ?? "")
        let alert = NSAlert()
        alert.messageText = "删除这张发票？"
        alert.informativeText = "「\(name)」会从归档目录移除，列表里也不再显示。"
        alert.addButton(withTitle: "删除")
        alert.addButton(withTitle: "取消")
        alert.alertStyle = .warning
        let screen = panels.first(where: { $0.partitionID == partitionID })?.screen
        guard runAlert(alert, on: screen) == .alertFirstButtonReturn else { return }
        deleteInvoice(partitionID, invoiceID: invoiceID)
    }

    func confirmDeleteReimbursedInvoices(_ partitionID: String) {
        if blockedByLock(partitionID, action: "删除已报销发票") { return }
        let reimbursed = config.invoices(of: partitionID).filter { InvoiceCatalog.isReimbursed($0) }
        guard !reimbursed.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = "删除已报销发票？"
        alert.informativeText = "将移除 \(reimbursed.count) 张已报销发票，归档目录里的对应文件也会一起删掉。"
        alert.addButton(withTitle: "删除")
        alert.addButton(withTitle: "取消")
        alert.alertStyle = .warning
        let screen = panels.first(where: { $0.partitionID == partitionID })?.screen
        guard runAlert(alert, on: screen) == .alertFirstButtonReturn else { return }
        deleteReimbursedInvoices(partitionID)
    }

    func deleteReimbursedInvoices(_ partitionID: String) {
        let directory = ensureInvoiceDirectory(for: partitionID)
        let reimbursed = config.invoices(of: partitionID).filter { InvoiceCatalog.isReimbursed($0) }
        for item in reimbursed {
            if let fileName = item["fileName"] as? String {
                InvoiceStore.deleteStoredFile(directory: directory, fileName: fileName, appSupport: appSupportDirectory)
            }
            if let invoiceID = item["id"] as? String {
                InvoiceDetailController.shared.closeIfShowing(invoiceID: invoiceID)
            }
        }
        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == partitionID }) else { return }
            var list = parts[i]["invoices"] as? [[String: Any]] ?? []
            list.removeAll { InvoiceCatalog.isReimbursed($0) }
            parts[i]["invoices"] = list
            raw["partitions"] = parts
        }
        saveSoon(0.2)
        autoFitHeight(partitionID)
    }

    func deleteInvoice(_ partitionID: String, invoiceID: String) {
        guard let item = config.invoices(of: partitionID).first(where: { ($0["id"] as? String) == invoiceID }),
              let fileName = item["fileName"] as? String else { return }
        let directory = ensureInvoiceDirectory(for: partitionID)
        InvoiceStore.deleteStoredFile(directory: directory, fileName: fileName, appSupport: appSupportDirectory)
        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == partitionID }) else { return }
            var list = parts[i]["invoices"] as? [[String: Any]] ?? []
            list.removeAll { ($0["id"] as? String) == invoiceID }
            parts[i]["invoices"] = list
            raw["partitions"] = parts
        }
        InvoiceDetailController.shared.closeIfShowing(invoiceID: invoiceID)
        saveSoon(0.2)
        autoFitHeight(partitionID)
    }

    func relocateInvoiceFolder(_ id: String, from oldFolder: String, to newFolder: String) throws -> String {
        let dest = try InvoiceStore.ensureDirectory(at: newFolder).path
        let names = config.invoices(of: id).compactMap { $0["fileName"] as? String }
        let mapping = oldFolder.isEmpty ? [:] : try InvoiceStore.relocateFiles(from: oldFolder, to: dest, fileNames: names)
        if !mapping.isEmpty {
            config.updateUI { raw in
                guard var parts = raw["partitions"] as? [[String: Any]],
                      let i = parts.firstIndex(where: { ($0["id"] as? String) == id }) else { return }
                var list = parts[i]["invoices"] as? [[String: Any]] ?? []
                for j in list.indices {
                    guard let name = list[j]["fileName"] as? String, let stored = mapping[name] else { continue }
                    list[j]["fileName"] = stored
                }
                parts[i]["invoices"] = list
                raw["partitions"] = parts
            }
        }
        if !oldFolder.isEmpty,
           InvoiceStore.isDefaultZoneDirectory(oldFolder, appSupport: appSupportDirectory),
           InvoiceStore.standardizedPath(oldFolder) != InvoiceStore.standardizedPath(dest) {
            try? FileManager.default.removeItem(atPath: oldFolder)
        }
        return dest
    }

    func revealInvoiceFolder(_ partitionID: String) {
        let directory = ensureInvoiceDirectory(for: partitionID)
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: directory)])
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

    func toggleInvoiceSort(_ id: String, by key: String) {
        let currentBy = config.str("invoiceSortBy", of: id) ?? "date"
        let currentOrder = config.str("invoiceSortOrder", of: id) ?? "desc"
        let nextOrder = currentBy == key ? (currentOrder == "desc" ? "asc" : "desc") : "desc"
        config.updateUI { raw in
            guard var parts = raw["partitions"] as? [[String: Any]],
                  let i = parts.firstIndex(where: { ($0["id"] as? String) == id }) else { return }
            parts[i]["invoiceSortBy"] = key
            parts[i]["invoiceSortOrder"] = nextOrder
            raw["partitions"] = parts
        }
        saveSoon(0.2)
    }
}
