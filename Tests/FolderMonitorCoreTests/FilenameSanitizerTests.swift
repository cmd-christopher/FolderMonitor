import Foundation
import Testing
@testable import FolderMonitorCore

@Suite("FilenameSanitizer Tests")
struct FilenameSanitizerTests {
    @Test("Builds standard YYYY-MM-DD - Title format")
    func dateDashTitleFormat() {
        let name = FilenameSanitizer.buildFilename(
            title: "State Farm Auto Insurance Policy",
            dateString: "2026-12-17",
            originalExtension: "pdf",
            format: .dateDashTitle
        )
        #expect(name == "2026-12-17 - State Farm Auto Insurance Policy.pdf")
    }

    @Test("Builds underscore and title-only formats")
    func alternateFormats() {
        let underscored = FilenameSanitizer.buildFilename(
            title: "Duke Energy Electric Bill",
            dateString: "2026-11-03",
            originalExtension: ".PDF",
            format: .dateUnderscoreTitle
        )
        #expect(underscored == "2026-11-03_Duke_Energy_Electric_Bill.pdf")

        let titleOnly = FilenameSanitizer.buildFilename(
            title: "Annual Budget Summary",
            dateString: "2026-11-03",
            originalExtension: "pdf",
            format: .titleOnly
        )
        #expect(titleOnly == "Annual Budget Summary.pdf")
    }

    @Test("Sanitizes illegal characters and avoids double dating or double extensions")
    func sanitizationEdgeCases() {
        let name = FilenameSanitizer.buildFilename(
            title: "2026-12-17 - ACME/Corp: Invoice #42*? .pdf",
            dateString: "2026-12-17",
            originalExtension: "pdf",
            format: .dateDashTitle
        )
        #expect(!name.contains("/"))
        #expect(!name.contains(":"))
        #expect(!name.contains("*"))
        #expect(!name.contains("?"))
        #expect(!name.hasSuffix(".pdf.pdf"))
        #expect(name.hasPrefix("2026-12-17 - "))
        #expect(!name.hasPrefix("2026-12-17 - 2026-12-17"))
    }

    @Test("Validates ISO dates strictly")
    func isoDateValidation() {
        #expect(FilenameSanitizer.normalizeISODate("2026-12-17") == "2026-12-17")
        #expect(FilenameSanitizer.normalizeISODate("Date: 2024-02-29") == "2024-02-29")
        #expect(FilenameSanitizer.normalizeISODate("2026-02-30") == nil)
        #expect(FilenameSanitizer.normalizeISODate("not-a-date") == nil)
    }

    @Test("Detects already-dated filenames")
    func alreadyDatedDetection() {
        #expect(FilenameSanitizer.startsWithISODate("2026-12-17 - Electric Bill.pdf"))
        #expect(FilenameSanitizer.startsWithISODate("2026-12-17_Electric_Bill.pdf"))
        #expect(!FilenameSanitizer.startsWithISODate("SCAN_20261217_001.pdf"))
        #expect(!FilenameSanitizer.startsWithISODate("Document.pdf"))
    }

    @Test("Deduplicates collisions cleanly")
    func collisionDeduplication() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("fm-uniq-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let first = tempDir.appendingPathComponent("2026-12-17 - Receipt.pdf")
        try Data("a".utf8).write(to: first)

        let second = FilenameSanitizer.uniqueDestinationURL(directory: tempDir, proposedFilename: "2026-12-17 - Receipt.pdf")
        #expect(second.lastPathComponent == "2026-12-17 - Receipt (2).pdf")

        // When excluding self, should return original URL
        let same = FilenameSanitizer.uniqueDestinationURL(
            directory: tempDir,
            proposedFilename: "2026-12-17 - Receipt.pdf",
            excludingCurrentURL: first
        )
        #expect(same.lastPathComponent == "2026-12-17 - Receipt.pdf")
    }
}
