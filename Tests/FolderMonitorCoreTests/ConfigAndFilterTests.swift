import Foundation
import Testing
@testable import FolderMonitorCore

@Suite("Config & FileFilter Tests")
struct ConfigAndFilterTests {
    @Test("Filters extensions and Synology/temp patterns accurately")
    func filterMatching() {
        let filter = FileFilter(allowedExtensions: ["pdf"])

        #expect(filter.matches(fileURL: URL(fileURLWithPath: "/tmp/Scanner/SCAN_0001.pdf")))
        #expect(filter.matches(fileURL: URL(fileURLWithPath: "/tmp/Scanner/Invoice.PDF")))
        #expect(!filter.matches(fileURL: URL(fileURLWithPath: "/tmp/Scanner/photo.jpg")))
        #expect(!filter.matches(fileURL: URL(fileURLWithPath: "/tmp/Scanner/.hidden.pdf")))
        #expect(!filter.matches(fileURL: URL(fileURLWithPath: "/tmp/Scanner/scan.pdf.tmp")))
        #expect(!filter.matches(fileURL: URL(fileURLWithPath: "/tmp/Scanner/scan.ocr_tmp.pdf")))
        #expect(!filter.matches(fileURL: URL(fileURLWithPath: "/tmp/Scanner/~temp.pdf")))
        #expect(!filter.matches(fileURL: URL(fileURLWithPath: "/tmp/Scanner/.SynologyWorkingDirectory/foo.pdf")))
    }

    @Test("Supports optional filename regex filter")
    func regexFiltering() {
        let filter = FileFilter(allowedExtensions: ["pdf"], filenameRegex: "^(SCAN|IMG)_\\d+")
        #expect(filter.matches(fileURL: URL(fileURLWithPath: "/tmp/SCAN_0042.pdf")))
        #expect(filter.matches(fileURL: URL(fileURLWithPath: "/tmp/img_100.pdf")))
        #expect(!filter.matches(fileURL: URL(fileURLWithPath: "/tmp/2026-12-17 - Tax Return.pdf")))
    }

    @Test("Round-trips AppConfig and HistoryStore JSON cleanly")
    func storagePersistence() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("fm-store-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let paths = AppStoragePaths(baseDirectory: tempDir)
        let configStore = ConfigStore(paths: paths)
        let historyStore = HistoryStore(paths: paths)

        let rule = WatchedFolderRule.synologyScannerPreset(folderPath: "/tmp/Scanner")
        let cfg = AppConfig(
            globalSettings: GlobalSettings(defaultOllamaModel: "llama3.2:latest"),
            rules: [rule]
        )

        try await configStore.save(cfg)
        let loadedCfg = try await configStore.load()
        #expect(loadedCfg == cfg)

        let rec = ActivityRecord(
            finishedAt: Date(),
            ruleID: rule.id,
            ruleName: rule.name,
            originalPath: "/tmp/Scanner/SCAN_1.pdf",
            currentPath: "/tmp/Scanner/2026-12-17 - Receipt.pdf",
            status: .completed,
            summary: "Renamed",
            transforms: [FileTransformRecord(kind: .rename, fromPath: "/tmp/Scanner/SCAN_1.pdf", toPath: "/tmp/Scanner/2026-12-17 - Receipt.pdf")]
        )
        try await historyStore.save([rec])
        let loadedHist = await historyStore.load()
        #expect(loadedHist.count == 1)
        #expect(loadedHist.first?.currentFilename == "2026-12-17 - Receipt.pdf")
    }
}
