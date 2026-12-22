import Foundation
import CryptoKit

/// 发票分区自己的目录：创建、复制导入、内容哈希、安全删除。
/// 原件只读；报销状态写在分区配置里，不改文件。
public enum InvoiceStore {
    public enum ImportOutcome: Equatable {
        case imported(fileName: String, hash: String)
        case duplicate(existingFileName: String)
        case unsupported
        case failed(String)
    }

    public static func invoicesRoot(appSupport: URL) -> URL {
        appSupport.appendingPathComponent("invoices", isDirectory: true)
    }

    public static func zoneDirectory(appSupport: URL, partitionID: String) -> URL {
        invoicesRoot(appSupport: appSupport).appendingPathComponent(partitionID, isDirectory: true)
    }

    @discardableResult
    public static func createZoneDirectory(appSupport: URL, partitionID: String) throws -> URL {
        let dir = zoneDirectory(appSupport: appSupport, partitionID: partitionID)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static func sha256Hex(ofFile path: String) -> String? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: [.mappedIfSafe]) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func uniqueFileName(_ preferred: String, in directory: URL) -> String {
        let ns = preferred as NSString
        let base = ns.deletingPathExtension
        let ext = ns.pathExtension
        var name = preferred
        var i = 2
        while FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path) {
            name = ext.isEmpty ? "\(base)-\(i)" : "\(base)-\(i).\(ext)"
            i += 1
        }
        return name
    }

    /// 把图片或 PDF 复制进分区目录。原路径保持不动。
    public static func importFile(from sourcePath: String, into directory: URL,
                                  existing: [[String: Any]]) -> ImportOutcome {
        guard InvoiceCatalog.isAllowedFile(sourcePath) else { return .unsupported }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: sourcePath, isDirectory: &isDir), !isDir.boolValue else {
            return .failed("找不到文件")
        }
        guard let hash = sha256Hex(ofFile: sourcePath) else { return .failed("读不出文件内容") }
        if let dup = InvoiceCatalog.duplicate(of: hash, in: existing) {
            let name = (dup["fileName"] as? String) ?? ""
            return .duplicate(existingFileName: name)
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let preferred = (sourcePath as NSString).lastPathComponent
            let stored = uniqueFileName(preferred, in: directory)
            let dest = directory.appendingPathComponent(stored)
            try FileManager.default.copyItem(at: URL(fileURLWithPath: sourcePath), to: dest)
            return .imported(fileName: stored, hash: hash)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// 只允许删应用自己建的发票目录，避免配置被改过后误删别处。
    public static func isInsideInvoicesRoot(_ path: String, appSupport: URL) -> Bool {
        let root = invoicesRoot(appSupport: appSupport).standardizedFileURL.path
        let target = URL(fileURLWithPath: path).standardizedFileURL.path
        return target == root || target.hasPrefix(root + "/")
    }

    public static func deleteZoneFiles(at path: String, appSupport: URL) throws {
        guard isInsideInvoicesRoot(path, appSupport: appSupport) else {
            throw NSError(domain: "InvoiceStore", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "发票目录不在应用数据范围内"])
        }
        if FileManager.default.fileExists(atPath: path) {
            try FileManager.default.removeItem(atPath: path)
        }
    }

    public static func storedPath(directory: String, fileName: String) -> String {
        (directory as NSString).appendingPathComponent(fileName)
    }

    /// 只删分区目录里的这一份副本，不碰导入前的原件。
    public static func deleteStoredFile(directory: String, fileName: String, appSupport: URL) {
        let path = storedPath(directory: directory, fileName: fileName)
        guard isInsideInvoicesRoot(path, appSupport: appSupport) else { return }
        try? FileManager.default.removeItem(atPath: path)
    }
}
