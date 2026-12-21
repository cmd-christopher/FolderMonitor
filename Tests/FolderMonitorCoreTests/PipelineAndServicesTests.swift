import Foundation
import AppKit
import PDFKit
import Testing
@testable import FolderMonitorCore

// MARK: - Test Helpers & Mocks

private struct MockOllamaClient: OllamaClientProtocol {
    let suggestion: RenameSuggestion

    func listModels(baseURL: String) async throws -> [OllamaModelInfo] {
        [OllamaModelInfo(name: "llama3.2:latest", sizeBytes: 4_000_000_000)]
    }

    func suggestFilename(
        baseURL: String,
        model: String,
        extractedText: String,
        originalFilename: String,
        pageOneImageBase64: String?,
        customInstructions: String,
        timeoutSeconds: TimeInterval
    ) async throws -> RenameSuggestion {
        suggestion
    }
}

private enum TestPDFFactory {
    /// Creates a real PDF with embedded searchable text.
    static func createSearchablePDF(at url: URL, text: String) throws {
        var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let consumer = CGDataConsumer(url: url as CFURL),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw NSError(domain: "TestPDFFactory", code: 1)
        }
        ctx.beginPDFPage(nil)
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 18),
            .foregroundColor: NSColor.black
        ]
        (text as NSString).draw(in: NSRect(x: 50, y: 600, width: 500, height: 140), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
        ctx.endPDFPage()
        ctx.closePDF()
    }

    /// Creates a real rasterized image-only PDF (NO text layer) like a Lexmark hardware scan.
    static func createScannedImageOnlyPDF(at url: URL, renderedText: String) throws {
        let width = 1200
        let height = 800
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw NSError(domain: "TestPDFFactory", code: 2)
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: 44),
            .foregroundColor: NSColor.black
        ]
        (renderedText as NSString).draw(in: NSRect(x: 80, y: 400, width: 1040, height: 320), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()

        guard let cgImage = rep.cgImage else {
            throw NSError(domain: "TestPDFFactory", code: 3)
        }

        var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 408)
        guard let consumer = CGDataConsumer(url: url as CFURL),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw NSError(domain: "TestPDFFactory", code: 4)
        }
        ctx.beginPDFPage(nil)
        ctx.draw(cgImage, in: mediaBox)
        ctx.endPDFPage()
        ctx.closePDF()
    }
}

@Suite("OCR, Pipeline & Watcher Integration Tests")
struct PipelineAndServicesTests {
    @Test("OCRs an image-only PDF and skips an already-searchable PDF")
    func realOCRServiceEndToEnd() async throws {
        let locator = ToolLocator()
        guard locator.findExecutable("ocrmypdf") != nil else {
            return
        }

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("fm-ocr-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let ocrService = OCRService()

        // 1. Image-only scanned PDF -> should need OCR, then become searchable
        let scannedURL = tempDir.appendingPathComponent("SCAN_0001.pdf")
        try TestPDFFactory.createScannedImageOnlyPDF(
            at: scannedURL,
            renderedText: "STATE FARM AUTO POLICY\nSTATEMENT DATE 2026-12-15\nAMOUNT DUE 145.00"
        )

        let before = try await ocrService.analyzePDF(at: scannedURL, minCharsPerPage: 5)
        #expect(before.needsOCR)

        let outcome = try await ocrService.processPDF(at: scannedURL, config: OCRActionConfig(), dryRun: false)
        switch outcome {
        case .performed:
            break
        default:
            Issue.record("Expected OCR to be performed, got \(outcome)")
        }

        let after = try await ocrService.analyzePDF(at: scannedURL, minCharsPerPage: 5)
        #expect(!after.needsOCR)
        #expect(after.totalChars > 15)

        // 2. Running OCR a second time should skip cleanly
        let secondOutcome = try await ocrService.processPDF(at: scannedURL, config: OCRActionConfig(), dryRun: false)
        switch secondOutcome {
        case .skippedAlreadySearchable:
            break
        default:
            Issue.record("Expected already-searchable PDF to be skipped, got \(secondOutcome)")
        }
    }

    @Test("Runs full pipeline: OCR -> Smart Rename -> Move -> Shell Script, and respects dry-run")
    func fullPipelineAndDryRun() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("fm-pipe-\(UUID().uuidString)", isDirectory: true)
        let incomingDir = tempDir.appendingPathComponent("Incoming", isDirectory: true)
        let archiveDir = tempDir.appendingPathComponent("Archive", isDirectory: true)
        let markerFile = tempDir.appendingPathComponent("script_marker.txt")
        try FileManager.default.createDirectory(at: incomingDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: archiveDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let pdfURL = incomingDir.appendingPathComponent("SCAN_9921.pdf")
        try TestPDFFactory.createSearchablePDF(at: pdfURL, text: "Duke Energy Electric Statement — Billing Date December 12, 2026 — Total Due $182.40")

        let mockOllama = MockOllamaClient(suggestion: RenameSuggestion(
            date: "2026-12-12",
            title: "Duke Energy Electric Statement",
            documentType: "Statement",
            confidence: "high",
            reasoning: "Header lists Duke Energy and billing date."
        ))

        let engine = PipelineEngine(
            ocrService: OCRService(),
            smartRenameService: SmartRenameService(ollamaClient: mockOllama),
            moveCopyService: MoveCopyService(),
            shellScriptService: ShellScriptService(),
            notificationService: NoOpNotificationService()
        )

        let rule = WatchedFolderRule(
            name: "Test Scanner",
            folderPath: incomingDir.path,
            actions: [
                .defaultOCR(),
                .defaultSmartRename(),
                FolderAction(kind: .moveOrCopy(MoveCopyActionConfig(mode: .move, destinationFolder: archiveDir.path))),
                FolderAction(kind: .runShellScript(ShellScriptActionConfig(
                    script: "printf '%s|%s' \"$FM_FILE_NAME\" \"$FM_RENAMED\" > '\(markerFile.path)'"
                ))),
                .defaultNotify()
            ]
        )

        // Dry run should NOT rename, move, or execute script
        let dryRecord = await engine.execute(fileURL: pdfURL, rule: rule, globalSettings: GlobalSettings(), dryRun: true)
        #expect(dryRecord.status == .completed)
        #expect(dryRecord.currentFilename == "2026-12-12 - Duke Energy Electric Statement.pdf")
        #expect(FileManager.default.fileExists(atPath: pdfURL.path))
        #expect(!FileManager.default.fileExists(atPath: markerFile.path))

        // Live run should execute everything cleanly
        let liveRecord = await engine.execute(fileURL: pdfURL, rule: rule, globalSettings: GlobalSettings(), dryRun: false)
        #expect(liveRecord.status == .completed)
        let expectedFinal = archiveDir.appendingPathComponent("2026-12-12 - Duke Energy Electric Statement.pdf")
        #expect(FileManager.default.fileExists(atPath: expectedFinal.path))
        #expect(!FileManager.default.fileExists(atPath: pdfURL.path))
        let markerContent = try String(contentsOf: markerFile, encoding: .utf8)
        #expect(markerContent == "2026-12-12 - Duke Energy Electric Statement.pdf|1")
    }

    @Test("Refuses to create fake folder under unmounted /Volumes path")
    func unmountedVolumeGuard() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("fm-vol-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("doc.pdf")
        try Data("%PDF-1.4\n%%EOF".utf8).write(to: fileURL)

        let service = MoveCopyService()
        let config = MoveCopyActionConfig(
            mode: .move,
            destinationFolder: "/Volumes/NonExistentFilingCabinet_Test/Receipts",
            createDestinationIfMissing: true
        )

        await #expect(throws: MoveCopyError.self) {
            _ = try await service.run(fileURL: fileURL, config: config)
        }
        #expect(!FileManager.default.fileExists(atPath: "/Volumes/NonExistentFilingCabinet_Test"))
    }

    @Test("MonitorCoordinator ignores pre-existing files, auto-processes new arrivals, supports undo without re-triggering, and processes existing on demand")
    func coordinatorLifecycleAndUndo() async throws {
        let baseDir = FileManager.default.temporaryDirectory.appendingPathComponent("fm-coord-\(UUID().uuidString)", isDirectory: true)
        let watchDir = baseDir.appendingPathComponent("Watch", isDirectory: true)
        let storeDir = baseDir.appendingPathComponent("Store", isDirectory: true)
        try FileManager.default.createDirectory(at: watchDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: storeDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: baseDir) }

        // Pre-existing file BEFORE watcher starts
        let existingURL = watchDir.appendingPathComponent("OLD_SCAN.pdf")
        try TestPDFFactory.createSearchablePDF(at: existingURL, text: "Old medical invoice from 2026-01-10")

        let mockOllama = MockOllamaClient(suggestion: RenameSuggestion(
            date: "2026-12-17",
            title: "Clinic Visit Summary",
            documentType: "Medical"
        ))
        let engine = PipelineEngine(
            ocrService: OCRService(),
            smartRenameService: SmartRenameService(ollamaClient: mockOllama),
            moveCopyService: MoveCopyService(),
            shellScriptService: ShellScriptService(),
            notificationService: NoOpNotificationService()
        )

        let coordinator = MonitorCoordinator(
            paths: AppStoragePaths(baseDirectory: storeDir),
            pipelineEngine: engine
        )

        let rule = WatchedFolderRule(
            name: "Scanner",
            folderPath: watchDir.path,
            isEnabled: true,
            actions: [.defaultSmartRename()]
        )
        let cfg = AppConfig(
            globalSettings: GlobalSettings(stabilityWaitSeconds: 0.15, stabilityMaxWaitSeconds: 5.0),
            rules: [rule]
        )

        _ = await coordinator.bootstrap()
        try await coordinator.updateConfig(cfg)
        defer { Task { await coordinator.stopAllWatchers() } }

        // Give watcher a moment; pre-existing file must remain untouched
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(FileManager.default.fileExists(atPath: existingURL.path))
        #expect(await coordinator.currentHistory().isEmpty)

        // Drop a NEW file into the watched folder
        let newURL = watchDir.appendingPathComponent("NEW_SCAN.pdf")
        try TestPDFFactory.createSearchablePDF(at: newURL, text: "Clinic Visit Summary dated December 17, 2026")

        // Poll up to 5 seconds for automatic processing
        var renamedRecord: ActivityRecord?
        for _ in 0..<50 {
            let hist = await coordinator.currentHistory()
            if let match = hist.first(where: { $0.originalFilename == "NEW_SCAN.pdf" && $0.status == .completed }) {
                renamedRecord = match
                break
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }

        let record = try #require(renamedRecord)
        #expect(record.currentFilename == "2026-12-17 - Clinic Visit Summary.pdf")
        #expect(FileManager.default.fileExists(atPath: record.currentPath))
        #expect(!FileManager.default.fileExists(atPath: newURL.path))
        #expect(FileManager.default.fileExists(atPath: existingURL.path))

        // Verify undo restores original name and does NOT re-trigger auto-rename
        let undone = try await coordinator.undoRecord(id: record.id)
        #expect(undone.undoneAt != nil)
        #expect(FileManager.default.fileExists(atPath: newURL.path))
        try await Task.sleep(nanoseconds: 700_000_000)
        #expect(FileManager.default.fileExists(atPath: newURL.path))

        // Now explicitly run "Process Existing Files" and confirm OLD_SCAN.pdf gets renamed
        let queued = await coordinator.processExistingFiles(ruleID: rule.id)
        #expect(queued >= 1)

        var processedOld = false
        for _ in 0..<50 {
            let hist = await coordinator.currentHistory()
            if hist.contains(where: { $0.originalFilename == "OLD_SCAN.pdf" && $0.status == .completed }) {
                processedOld = true
                break
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        #expect(processedOld)
    }
}
