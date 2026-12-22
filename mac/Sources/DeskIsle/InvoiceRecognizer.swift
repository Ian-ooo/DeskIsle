import Foundation
import AppKit
import PDFKit
import Vision
import DeskIsleCore

/// 本机尽力识别：电子 PDF 先读文本层，没有文字再渲染后走 Vision；图片直接 OCR。
/// 失败时返回空草稿，导入流程仍保留文件。
enum InvoiceRecognizer {
    static func recognize(filePath: String) -> InvoiceFields.Draft {
        let text = extractText(filePath: filePath)
        return InvoiceFields.extract(from: text)
    }

    static func extractText(filePath: String) -> String {
        let ext = (filePath as NSString).pathExtension.lowercased()
        if ext == "pdf" {
            if let layered = pdfText(filePath), layered.trimmingCharacters(in: .whitespacesAndNewlines).count >= 8 {
                return layered
            }
            if let image = pdfFirstPageImage(filePath) {
                return ocr(image)
            }
            return ""
        }
        guard let image = NSImage(contentsOfFile: filePath) else { return "" }
        return ocr(image)
    }

    static func pdfText(_ path: String) -> String? {
        guard let doc = PDFDocument(url: URL(fileURLWithPath: path)) else { return nil }
        var parts: [String] = []
        for i in 0..<doc.pageCount {
            if let s = doc.page(at: i)?.string, !s.isEmpty { parts.append(s) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    static func pdfFirstPageImage(_ path: String) -> NSImage? {
        guard let doc = PDFDocument(url: URL(fileURLWithPath: path)),
              let page = doc.page(at: 0) else { return nil }
        let bounds = page.bounds(for: .mediaBox)
        let scale: CGFloat = 2
        let size = NSSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
        let image = NSImage(size: size)
        image.lockFocus()
        if let ctx = NSGraphicsContext.current?.cgContext {
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))
            ctx.saveGState()
            ctx.scaleBy(x: scale, y: scale)
            page.draw(with: .mediaBox, to: ctx)
            ctx.restoreGState()
        }
        image.unlockFocus()
        return image
    }

    static func thumbnail(filePath: String, side: CGFloat = 36) -> NSImage? {
        let ext = (filePath as NSString).pathExtension.lowercased()
        let source: NSImage?
        if ext == "pdf" {
            source = pdfFirstPageImage(filePath)
        } else {
            source = NSImage(contentsOfFile: filePath)
        }
        guard let source else { return nil }
        let target = NSImage(size: NSSize(width: side, height: side))
        target.lockFocus()
        source.draw(in: NSRect(x: 0, y: 0, width: side, height: side),
                    from: .zero, operation: .copy, fraction: 1)
        target.unlockFocus()
        return target
    }

    static func ocr(_ image: NSImage) -> String {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let cg = rep.cgImage else { return "" }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return ""
        }
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return lines.joined(separator: "\n")
    }
}
