import Foundation
import CryptoKit

/// 发票分区自己的目录：创建、移入归档、内容哈希、安全删除。
/// 导入成功后原文件离开原位置；报销状态写在分区配置里，不改归档文件内容。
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

    @discardableResult
    public static func ensureDirectory(at path: String) throws -> URL {
        let dir = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static func standardizedPath(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.path
    }

    public static func isInsideDirectory(_ path: String, directory: String) -> Bool {
        let root = standardizedPath(directory)
        let target = standardizedPath(path)
        return target == root || target.hasPrefix(root + "/")
    }

    /// 应用自己建的分区目录：`invoices/<分区 id>`。根目录本身不算。
    public static func isDefaultZoneDirectory(_ path: String, appSupport: URL) -> Bool {
        let root = invoicesRoot(appSupport: appSupport).standardizedFileURL.path
        let target = standardizedPath(path)
        guard target.hasPrefix(root + "/") else { return false }
        let rest = String(target.dropFirst(root.count + 1))
        return !rest.isEmpty && !rest.contains("/")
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

    /// 把图片或 PDF 移进分区目录。成功后原路径上的文件进入废纸篓。
    /// 已经在发票归档目录里的文件只复制，避免把归档自己删掉。
    public static func importFile(from sourcePath: String, into directory: URL,
                                  existing: [[String: Any]], appSupport: URL? = nil) -> ImportOutcome {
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
            let source = URL(fileURLWithPath: sourcePath)
            try FileManager.default.copyItem(at: source, to: dest)
            removeImportedSource(source, zone: directory, appSupport: appSupport)
            return .imported(fileName: stored, hash: hash)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// 导入成功后清掉原位置的文件。当前归档目录、以及其他分区的默认归档目录里的文件不动。
    static func removeImportedSource(_ source: URL, zone: URL, appSupport: URL?) {
        let sourcePath = source.standardizedFileURL.path
        if isInsideDirectory(sourcePath, directory: zone.path) { return }
        if let appSupport, isInsideInvoicesRoot(sourcePath, appSupport: appSupport) { return }
        try? FileManager.default.trashItem(at: source, resultingItemURL: nil)
    }

    /// 把已归档文件搬到新目录。同名冲突时自动改名，返回旧文件名到新文件名。
    public static func relocateFiles(from oldDirectory: String, to newDirectory: String,
                                     fileNames: [String]) throws -> [String: String] {
        let dest = try ensureDirectory(at: newDirectory)
        var mapping: [String: String] = [:]
        for name in fileNames where !name.isEmpty {
            let source = storedPath(directory: oldDirectory, fileName: name)
            guard FileManager.default.fileExists(atPath: source) else {
                mapping[name] = name
                continue
            }
            let stored = uniqueFileName(name, in: dest)
            let target = dest.appendingPathComponent(stored)
            if URL(fileURLWithPath: source).standardizedFileURL.path == target.standardizedFileURL.path {
                mapping[name] = name
                continue
            }
            try FileManager.default.moveItem(at: URL(fileURLWithPath: source), to: target)
            mapping[name] = stored
        }
        return mapping
    }

    /// 只允许删应用自己建的发票目录，避免配置被改过后误删别处。
    public static func isInsideInvoicesRoot(_ path: String, appSupport: URL) -> Bool {
        let root = invoicesRoot(appSupport: appSupport).standardizedFileURL.path
        let target = URL(fileURLWithPath: path).standardizedFileURL.path
        return target == root || target.hasPrefix(root + "/")
    }

    public static func deleteZoneFiles(at path: String, appSupport: URL, fileNames: [String] = []) throws {
        if isDefaultZoneDirectory(path, appSupport: appSupport) {
            if FileManager.default.fileExists(atPath: path) {
                try FileManager.default.removeItem(atPath: path)
            }
            return
        }
        // 用户自选目录只删本分区记下的发票文件，不删整个文件夹。
        for name in fileNames where !name.isEmpty {
            let file = storedPath(directory: path, fileName: name)
            guard isInsideDirectory(file, directory: path) else { continue }
            try? FileManager.default.removeItem(atPath: file)
        }
    }

    public static func storedPath(directory: String, fileName: String) -> String {
        (directory as NSString).appendingPathComponent(fileName)
    }

    /// 只删分区目录里的这一份归档文件。
    public static func deleteStoredFile(directory: String, fileName: String, appSupport: URL) {
        let path = storedPath(directory: directory, fileName: fileName)
        let allowed = isInsideDirectory(path, directory: directory)
            || isInsideInvoicesRoot(path, appSupport: appSupport)
        guard allowed else { return }
        try? FileManager.default.removeItem(atPath: path)
    }
}
