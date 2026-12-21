import Foundation

public struct ToolStatus: Identifiable, Hashable, Sendable {
    public let name: String
    public let path: String?
    public let purpose: String
    public let installHint: String

    public var id: String { name }
    public var isAvailable: Bool { path != nil }

    public init(name: String, path: String?, purpose: String, installHint: String) {
        self.name = name
        self.path = path
        self.purpose = purpose
        self.installHint = installHint
    }
}

public struct ToolLocator: Sendable {
    public let searchPaths: [String]

    public init(searchPaths: [String] = GlobalSettings.defaultToolPaths) {
        self.searchPaths = searchPaths
    }

    public func combinedPATH() -> String {
        let envPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let existing = envPath.split(separator: ":").map(String.init)
        var ordered: [String] = []
        var seen: Set<String> = []
        for p in searchPaths + existing {
            let trimmed = p.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !seen.contains(trimmed) else { continue }
            seen.insert(trimmed)
            ordered.append(trimmed)
        }
        return ordered.joined(separator: ":")
    }

    public func findExecutable(_ name: String) -> String? {
        let fm = FileManager.default
        if name.contains("/") {
            return fm.isExecutableFile(atPath: name) ? name : nil
        }

        for dir in combinedPATH().split(separator: ":").map(String.init) {
            let candidate = URL(fileURLWithPath: dir).appendingPathComponent(name).path
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    public func checkPrerequisites() -> [ToolStatus] {
        [
            ToolStatus(
                name: "ocrmypdf",
                path: findExecutable("ocrmypdf"),
                purpose: "Adds searchable OCR text layer to PDFs",
                installHint: "brew install ocrmypdf"
            ),
            ToolStatus(
                name: "pdftotext",
                path: findExecutable("pdftotext"),
                purpose: "Inspects PDF text layer per page",
                installHint: "brew install poppler"
            ),
            ToolStatus(
                name: "pdfinfo",
                path: findExecutable("pdfinfo"),
                purpose: "Reads PDF page counts and metadata",
                installHint: "brew install poppler"
            ),
            ToolStatus(
                name: "tesseract",
                path: findExecutable("tesseract"),
                purpose: "OCR engine used by ocrmypdf",
                installHint: "brew install tesseract"
            )
        ]
    }
}
