import Foundation
import PDFKit

public struct PDFTextLayerAnalysis: Sendable, Equatable {
    public let pageCount: Int
    public let totalChars: Int
    public let pagesWithText: [Int]
    public let pagesWithoutText: [Int]

    public var hasFullText: Bool {
        pagesWithoutText.isEmpty && pageCount > 0
    }

    public var needsOCR: Bool {
        !hasFullText
    }

    public init(pageCount: Int, totalChars: Int, pagesWithText: [Int], pagesWithoutText: [Int]) {
        self.pageCount = pageCount
        self.totalChars = totalChars
        self.pagesWithText = pagesWithText
        self.pagesWithoutText = pagesWithoutText
    }
}

public enum OCROutcome: Sendable, Equatable {
    case performed(analysis: PDFTextLayerAnalysis, details: String)
    case skippedAlreadySearchable(analysis: PDFTextLayerAnalysis)
    case skippedNotPDF
    case dryRunWouldPerform(analysis: PDFTextLayerAnalysis)
}

public enum OCRServiceError: Error, LocalizedError, Sendable {
    case toolMissing(String)
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .toolMissing(let tool):
            return "Required tool '\(tool)' not found. Install via Homebrew (e.g. brew install \(tool == "pdftotext" ? "poppler" : tool))."
        case .failed(let message):
            return message
        }
    }
}

public protocol OCRServiceProtocol: Sendable {
    func analyzePDF(at url: URL, minCharsPerPage: Int) async throws -> PDFTextLayerAnalysis
    func processPDF(
        at url: URL,
        config: OCRActionConfig,
        dryRun: Bool,
        onBeforeReplace: (@Sendable (URL) async -> Void)?
    ) async throws -> OCROutcome
}

public struct OCRService: OCRServiceProtocol, Sendable {
    public let toolPaths: [String]
    public let timeoutSeconds: TimeInterval

    public init(toolPaths: [String] = GlobalSettings.defaultToolPaths, timeoutSeconds: TimeInterval = 300) {
        self.toolPaths = toolPaths
        self.timeoutSeconds = timeoutSeconds
    }

    public func analyzePDF(at url: URL, minCharsPerPage: Int = 5) async throws -> PDFTextLayerAnalysis {
        let locator = ToolLocator(searchPaths: toolPaths)
        let pageCount = await detectPageCount(url: url, locator: locator)
        let effectiveMin = max(1, minCharsPerPage)

        if let pdftotext = locator.findExecutable("pdftotext") {
            var pagesWithText: [Int] = []
            var pagesWithoutText: [Int] = []
            var totalChars = 0

            for page in 1...max(1, pageCount) {
                let res = try? await ProcessRunner.run(
                    executablePath: pdftotext,
                    arguments: ["-f", "\(page)", "-l", "\(page)", url.path, "-"],
                    timeoutSeconds: 30,
                    toolPaths: toolPaths
                )
                if let res, res.exitCode == 0 {
                    let count = res.stdout.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count
                    totalChars += count
                    if count >= effectiveMin {
                        pagesWithText.append(page)
                    } else {
                        pagesWithoutText.append(page)
                    }
                } else {
                    pagesWithoutText.append(page)
                }
            }

            let thresholdTotal = effectiveMin * max(1, pageCount)
            if pagesWithoutText.isEmpty && totalChars < thresholdTotal {
                // Edge case where aggregate text fell below threshold
                pagesWithoutText = Array(1...max(1, pageCount))
                pagesWithText = []
            }

            return PDFTextLayerAnalysis(
                pageCount: max(1, pageCount),
                totalChars: totalChars,
                pagesWithText: pagesWithText,
                pagesWithoutText: pagesWithoutText
            )
        }

        // Fallback to native PDFKit analysis
        guard let doc = PDFDocument(url: url) else {
            throw OCRServiceError.failed("Unable to open PDF for text analysis.")
        }
        let count = max(1, doc.pageCount)
        var withText: [Int] = []
        var withoutText: [Int] = []
        var total = 0

        for idx in 0..<doc.pageCount {
            let raw = doc.page(at: idx)?.string ?? ""
            let chars = raw.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count
            total += chars
            if chars >= effectiveMin {
                withText.append(idx + 1)
            } else {
                withoutText.append(idx + 1)
            }
        }

        return PDFTextLayerAnalysis(
            pageCount: count,
            totalChars: total,
            pagesWithText: withText,
            pagesWithoutText: withoutText
        )
    }

    public func processPDF(
        at url: URL,
        config: OCRActionConfig,
        dryRun: Bool = false,
        onBeforeReplace: (@Sendable (URL) async -> Void)? = nil
    ) async throws -> OCROutcome {
        guard url.pathExtension.lowercased() == "pdf" else {
            return .skippedNotPDF
        }

        let analysis = try await analyzePDF(at: url, minCharsPerPage: config.minCharsPerPage)

        if !config.forceOCR && config.skipIfHasText && analysis.hasFullText {
            return .skippedAlreadySearchable(analysis: analysis)
        }

        if dryRun {
            return .dryRunWouldPerform(analysis: analysis)
        }

        let locator = ToolLocator(searchPaths: toolPaths)
        guard let ocrmypdf = locator.findExecutable("ocrmypdf") else {
            throw OCRServiceError.toolMissing("ocrmypdf")
        }

        if config.keepBackup {
            let backupURL = url.appendingPathExtension("bak")
            if FileManager.default.fileExists(atPath: backupURL.path) {
                try? FileManager.default.removeItem(at: backupURL)
            }
            try FileManager.default.copyItem(at: url, to: backupURL)
        }

        // Write output to system temp directory so Synology Drive does not sync intermediate files
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FolderMonitor-OCR-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let tempOutURL = tempDir.appendingPathComponent(url.lastPathComponent)

        var args: [String] = []
        if config.forceOCR {
            args.append("--force-ocr")
        } else {
            args.append("--skip-text")
        }
        args.append("--output-type=\(config.outputType.rawValue)")
        if config.deskew {
            args.append("--deskew")
        }
        if config.rotatePages {
            args.append("--rotate-pages")
        }
        args.append(url.path)
        args.append(tempOutURL.path)

        let result = try await ProcessRunner.run(
            executablePath: ocrmypdf,
            arguments: args,
            timeoutSeconds: timeoutSeconds,
            toolPaths: toolPaths
        )

        if result.timedOut {
            throw OCRServiceError.failed("ocrmypdf timed out after \(Int(timeoutSeconds))s.")
        }

        if result.exitCode == 6 {
            return .skippedAlreadySearchable(analysis: analysis)
        }

        guard result.exitCode == 0 else {
            let msg = [result.stderr, result.stdout]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty } ?? "Exit code \(result.exitCode)"
            throw OCRServiceError.failed("OCR failed: \(msg)")
        }

        guard FileManager.default.fileExists(atPath: tempOutURL.path) else {
            throw OCRServiceError.failed("OCR finished without producing an output PDF.")
        }

        if let onBeforeReplace {
            await onBeforeReplace(url)
        }

        try replaceFileAtomically(originalURL: url, with: tempOutURL)

        let summary = "OCRed \(analysis.pagesWithoutText.isEmpty ? analysis.pageCount : analysis.pagesWithoutText.count)/\(analysis.pageCount) page(s)"
        return .performed(analysis: analysis, details: summary)
    }

    private func replaceFileAtomically(originalURL: URL, with tempURL: URL) throws {
        let fm = FileManager.default
        do {
            _ = try fm.replaceItemAt(originalURL, withItemAt: tempURL, backupItemName: nil, options: [])
        } catch {
            // Cross-volume fallback: stage hidden sibling then POSIX replace
            let stagingURL = originalURL.deletingLastPathComponent()
                .appendingPathComponent(".\(originalURL.deletingPathExtension().lastPathComponent).ocr_tmp.\(UUID().uuidString).pdf")
            defer { try? fm.removeItem(at: stagingURL) }
            try fm.copyItem(at: tempURL, to: stagingURL)
            if rename(stagingURL.path, originalURL.path) != 0 {
                throw OCRServiceError.failed("Failed to atomically replace PDF: \(String(cString: strerror(errno)))")
            }
        }
    }

    private func detectPageCount(url: URL, locator: ToolLocator) async -> Int {
        if let doc = PDFDocument(url: url), doc.pageCount > 0 {
            return doc.pageCount
        }
        if let pdfinfo = locator.findExecutable("pdfinfo") {
            if let res = try? await ProcessRunner.run(
                executablePath: pdfinfo,
                arguments: [url.path],
                timeoutSeconds: 15,
                toolPaths: toolPaths
            ), res.exitCode == 0 {
                for line in res.stdout.components(separatedBy: .newlines) {
                    if line.hasPrefix("Pages:") {
                        let value = line.replacingOccurrences(of: "Pages:", with: "").trimmingCharacters(in: .whitespaces)
                        if let count = Int(value), count > 0 {
                            return count
                        }
                    }
                }
            }
        }
        return 1
    }
}
