import Foundation
import PDFKit
import AppKit

public struct ExtractedDocumentContent: Sendable {
    public let text: String
    public let pageCount: Int
    public let firstPageImageBase64: String?

    public init(text: String, pageCount: Int, firstPageImageBase64: String? = nil) {
        self.text = text
        self.pageCount = pageCount
        self.firstPageImageBase64 = firstPageImageBase64
    }
}

public struct PDFTextExtractor: Sendable {
    public let toolPaths: [String]
    public let maxCharacters: Int

    public init(toolPaths: [String] = GlobalSettings.defaultToolPaths, maxCharacters: Int = 6000) {
        self.toolPaths = toolPaths
        self.maxCharacters = maxCharacters
    }

    public func extractContent(
        from fileURL: URL,
        maxPages: Int = 5,
        includeVisionFallback: Bool = true
    ) async -> ExtractedDocumentContent {
        let ext = fileURL.pathExtension.lowercased()
        if ext == "pdf" {
            return await extractFromPDF(fileURL: fileURL, maxPages: max(1, maxPages), includeVisionFallback: includeVisionFallback)
        }

        // Plain-text / structured text file support
        let textExtensions: Set<String> = ["txt", "md", "markdown", "csv", "json", "xml", "log", "html", "htm", "yaml", "yml"]
        if textExtensions.contains(ext),
           let raw = try? String(contentsOf: fileURL, encoding: .utf8) {
            return ExtractedDocumentContent(text: String(raw.prefix(maxCharacters)), pageCount: 1)
        }

        if ext == "rtf",
           let data = try? Data(contentsOf: fileURL),
           let attr = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) {
            return ExtractedDocumentContent(text: String(attr.string.prefix(maxCharacters)), pageCount: 1)
        }

        // Image files (PNG/JPEG/TIFF/HEIC) -> pass directly as vision image if enabled
        let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "tiff", "tif", "heic", "webp"]
        if includeVisionFallback && imageExtensions.contains(ext),
           let base64 = renderImageFileToBase64JPEG(url: fileURL, maxDimension: 1200) {
            return ExtractedDocumentContent(text: "", pageCount: 1, firstPageImageBase64: base64)
        }

        return ExtractedDocumentContent(text: "", pageCount: 1)
    }

    private func extractFromPDF(fileURL: URL, maxPages: Int, includeVisionFallback: Bool) async -> ExtractedDocumentContent {
        var collectedText = ""
        var pageCount = 1

        // Prefer PDFKit first (fast, in-process)
        if let doc = PDFDocument(url: fileURL) {
            pageCount = max(1, doc.pageCount)
            let inspectCount = min(doc.pageCount, maxPages)
            var chunks: [String] = []
            for idx in 0..<inspectCount {
                if let pageStr = doc.page(at: idx)?.string,
                   !pageStr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    chunks.append("--- Page \(idx + 1) ---\n\(pageStr)")
                }
            }
            collectedText = chunks.joined(separator: "\n\n")
        }

        // If PDFKit yielded minimal text, try pdftotext as fallback
        let nonWhitespaceCount = collectedText.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count
        if nonWhitespaceCount < 20 {
            let locator = ToolLocator(searchPaths: toolPaths)
            if let pdftotext = locator.findExecutable("pdftotext") {
                if let res = try? await ProcessRunner.run(
                    executablePath: pdftotext,
                    arguments: ["-f", "1", "-l", "\(maxPages)", fileURL.path, "-"],
                    timeoutSeconds: 30,
                    toolPaths: toolPaths
                ), res.exitCode == 0 {
                    let altCount = res.stdout.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count
                    if altCount > nonWhitespaceCount {
                        collectedText = res.stdout
                    }
                }
            }
        }

        let trimmedText = String(collectedText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxCharacters))
        let finalCharCount = trimmedText.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count

        var imageBase64: String?
        if includeVisionFallback && finalCharCount < 25 {
            imageBase64 = renderPDFPageToBase64JPEG(url: fileURL, pageIndex: 0, maxDimension: 1200)
        }

        return ExtractedDocumentContent(
            text: trimmedText,
            pageCount: pageCount,
            firstPageImageBase64: imageBase64
        )
    }

    private func renderPDFPageToBase64JPEG(url: URL, pageIndex: Int, maxDimension: CGFloat) -> String? {
        guard let doc = PDFDocument(url: url),
              let page = doc.page(at: pageIndex) else {
            return nil
        }
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else { return nil }

        let scale = min(maxDimension / bounds.width, maxDimension / bounds.height, 2.0)
        let targetSize = NSSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
        let image = page.thumbnail(of: targetSize, for: .mediaBox)
        return encodeImageToBase64JPEG(image)
    }

    private func renderImageFileToBase64JPEG(url: URL, maxDimension: CGFloat) -> String? {
        guard let image = NSImage(contentsOf: url) else { return nil }
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(maxDimension / size.width, maxDimension / size.height, 1.0)
        if scale >= 0.99 {
            return encodeImageToBase64JPEG(image)
        }
        let targetSize = NSSize(width: max(1, size.width * scale), height: max(1, size.height * scale))
        let resized = NSImage(size: targetSize)
        resized.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: targetSize), from: NSRect(origin: .zero, size: size), operation: .copy, fraction: 1.0)
        resized.unlockFocus()
        return encodeImageToBase64JPEG(resized)
    }

    private func encodeImageToBase64JPEG(_ image: NSImage) -> String? {
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else {
            return nil
        }
        return jpeg.base64EncodedString()
    }
}
