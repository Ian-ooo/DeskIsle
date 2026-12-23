import XCTest
@testable import DeskIsleCore

final class InvoiceFieldsTests: XCTestCase {
    func testExtractsVatInvoiceDraft() {
        let text = """
        电子发票
        发票号码 2431200000001280
        购买方
        名称：上海星河科技有限公司
        纳税人识别号 91310000MA1K00000X
        开票日期 2026年12月08日
        货物或应税劳务 技术服务费
        金额 1207.55
        税额 72.45
        价税合计（小写）¥1,280.00
        """
        let draft = InvoiceFields.extract(from: text)
        XCTAssertEqual(draft.title, "上海星河科技有限公司")
        XCTAssertEqual(draft.amount, 1280.00)
        XCTAssertEqual(draft.date, "2026-12-08")
        XCTAssertEqual(draft.number, "2431200000001280")
    }

    func testDoesNotTakeTaxAsTotal() {
        let text = """
        税额 ¥72.45
        价税合计 ¥1,280.00
        """
        XCTAssertEqual(InvoiceFields.extract(from: text).amount, 1280.00)
    }

    func testEmptyWhenNothingRecognized() {
        let draft = InvoiceFields.extract(from: "随手拍的一张纸")
        XCTAssertTrue(draft.isEmpty)
    }

    func testFullWidthDigits() {
        let draft = InvoiceFields.extract(from: "开票日期 ２０２６年１２月０８日 价税合计 ¥１２８０．００")
        XCTAssertEqual(draft.date, "2026-12-08")
        XCTAssertEqual(draft.amount, 1280.00)
    }

    func testAmountWithoutThousandsSeparator() {
        let draft = InvoiceFields.extract(from: "价税合计（大写）\n（小写） ¥2703.00")
        XCTAssertEqual(draft.amount, 2703.00)
    }

    func testTitleWhenBuyerLabelIsSplitByOCR() {
        let text = """
        购
        买
        名称：泰和泰（北京）律师事务所
        方
        销售方
        名称：唯品会（简阳）电子商务有限公司
        开票日期：
        2026年12月21日
        （小写） ¥2703.00
        """
        let draft = InvoiceFields.extract(from: text)
        XCTAssertEqual(draft.title, "泰和泰（北京）律师事务所")
        XCTAssertEqual(draft.amount, 2703.00)
        XCTAssertEqual(draft.date, "2026-12-21")
    }

    func testInvoiceNumberWhenLabelAndValueAreSplitByOCR() {
        let text = """
        发票号码：
        开票日期：
        26517000000946493200
        2026年12月21日
        """
        XCTAssertEqual(InvoiceFields.extract(from: text).number, "26517000000946493200")
    }

    func testPaperInvoiceNumberCombinesCodeAndNumber() {
        let text = """
        发票代码：011002000311
        发票号码：12345678
        """
        XCTAssertEqual(InvoiceFields.extract(from: text).number, "011002000311-12345678")
    }
}

final class InvoiceCatalogTests: XCTestCase {
    private func item(id: String, file: String, title: String = "", amount: Double? = nil,
                      date: String = "", reimbursed: Bool = false, hash: String = "") -> [String: Any] {
        var d: [String: Any] = [
            "id": id, "fileName": file, "title": title, "date": date,
            "reimbursed": reimbursed, "contentHash": hash
        ]
        if let amount { d["amount"] = amount }
        return d
    }

    func testDisplayTitleFallsBackToFileName() {
        XCTAssertEqual(InvoiceCatalog.displayTitle(title: "", fileName: "ticket.pdf"), "ticket.pdf")
        XCTAssertEqual(InvoiceCatalog.displayTitle(title: "星河", fileName: "ticket.pdf"), "星河")
    }

    func testFilterAndMonthlyTotal() {
        let items = [
            item(id: "1", file: "a.pdf", amount: 100, date: "2026-12-08"),
            item(id: "2", file: "b.pdf", amount: 50, date: "2026-12-09", reimbursed: true),
            item(id: "3", file: "c.pdf", amount: 20, date: "2026-11-01"),
            item(id: "4", file: "d.pdf")
        ]
        XCTAssertEqual(InvoiceCatalog.visible(items, filter: "unreimbursed", query: "", sortBy: "date", order: "desc").count, 3)
        XCTAssertEqual(InvoiceCatalog.visible(items, filter: "reimbursed", query: "", sortBy: "date", order: "desc").count, 1)

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 22))!
        XCTAssertEqual(InvoiceCatalog.monthlyUnreimbursedTotal(items, now: now, calendar: cal), 100)
    }

    func testDuplicateUsesInvoiceNumber() {
        let items = [
            item(id: "1", file: "photo.jpg", hash: "aaa"),
            item(id: "2", file: "scan.pdf", hash: "bbb")
        ]
        var numbered = items
        numbered[0]["invoiceNumber"] = "26517000000946493200"
        numbered[1]["invoiceNumber"] = "26517000000946493200"
        XCTAssertEqual(InvoiceCatalog.duplicate(ofNumber: "26517000000946493200", in: numbered, excludingID: "2")?["id"] as? String, "1")
        XCTAssertNil(InvoiceCatalog.duplicate(ofNumber: "", in: numbered))
        XCTAssertNil(InvoiceCatalog.duplicate(of: "ccc", in: numbered))
    }

    func testSortMissingValuesLast() {
        let items = [
            item(id: "1", file: "a.pdf"),
            item(id: "2", file: "b.pdf", amount: 10, date: "2026-12-01"),
            item(id: "3", file: "c.pdf", amount: 30, date: "2026-12-08")
        ]
        let byDate = InvoiceCatalog.sorted(items, by: "date", order: "desc")
        XCTAssertEqual(byDate.map { $0["id"] as? String }, ["3", "2", "1"])
        let byAmount = InvoiceCatalog.sorted(items, by: "amount", order: "desc")
        XCTAssertEqual(byAmount.map { $0["id"] as? String }, ["3", "2", "1"])
    }
}

final class InvoiceStoreTests: XCTestCase {
    func testImportMovesOriginalThenDetectsDuplicate() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("deskisle-invoice-\(UUID().uuidString)")
        let support = root.appendingPathComponent("support")
        let sourceDir = root.appendingPathComponent("src")
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let source = sourceDir.appendingPathComponent("ticket.pdf")
        try Data("invoice-bytes".utf8).write(to: source)
        let zone = try InvoiceStore.createZoneDirectory(appSupport: support, partitionID: "zone-1")

        let first = InvoiceStore.importFile(from: source.path, into: zone, existing: [], appSupport: support)
        guard case let .imported(fileName, hash) = first else {
            return XCTFail("第一次导入应成功")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path), "导入成功后原位置不应再留文件")
        XCTAssertTrue(FileManager.default.fileExists(atPath: zone.appendingPathComponent(fileName).path))

        let again = sourceDir.appendingPathComponent("ticket-again.pdf")
        try Data("invoice-bytes".utf8).write(to: again)
        let existing: [[String: Any]] = [["fileName": fileName, "contentHash": hash]]
        let second = InvoiceStore.importFile(from: again.path, into: zone, existing: existing, appSupport: support)
        guard case .duplicate = second else {
            return XCTFail("同一内容再次导入应判定为重复")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: again.path), "判定重复时原文件应留在原处")
    }

    func testDeleteOnlyTouchesAppInvoiceDirectory() throws {
        let support = FileManager.default.temporaryDirectory.appendingPathComponent("deskisle-support-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: support) }
        let zone = try InvoiceStore.createZoneDirectory(appSupport: support, partitionID: "z")
        try Data("x".utf8).write(to: zone.appendingPathComponent("a.pdf"))
        XCTAssertTrue(InvoiceStore.isInsideInvoicesRoot(zone.path, appSupport: support))
        XCTAssertFalse(InvoiceStore.isInsideInvoicesRoot("/tmp/elsewhere", appSupport: support))
        try InvoiceStore.deleteZoneFiles(at: zone.path, appSupport: support)
        XCTAssertFalse(FileManager.default.fileExists(atPath: zone.path))
    }

    func testCustomFolderDeleteKeepsUnrelatedFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("deskisle-custom-\(UUID().uuidString)")
        let support = root.appendingPathComponent("support")
        let custom = root.appendingPathComponent("user-invoices")
        try FileManager.default.createDirectory(at: custom, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("keep".utf8).write(to: custom.appendingPathComponent("notes.txt"))
        try Data("invoice".utf8).write(to: custom.appendingPathComponent("a.pdf"))
        try InvoiceStore.deleteZoneFiles(at: custom.path, appSupport: support, fileNames: ["a.pdf"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: custom.appendingPathComponent("notes.txt").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: custom.appendingPathComponent("a.pdf").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: custom.path))
    }

    func testRelocateMovesListedFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("deskisle-move-\(UUID().uuidString)")
        let from = root.appendingPathComponent("from")
        let to = root.appendingPathComponent("to")
        try FileManager.default.createDirectory(at: from, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("invoice".utf8).write(to: from.appendingPathComponent("a.pdf"))
        let mapping = try InvoiceStore.relocateFiles(from: from.path, to: to.path, fileNames: ["a.pdf"])
        XCTAssertEqual(mapping["a.pdf"], "a.pdf")
        XCTAssertFalse(FileManager.default.fileExists(atPath: from.appendingPathComponent("a.pdf").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: to.appendingPathComponent("a.pdf").path))
    }
}
