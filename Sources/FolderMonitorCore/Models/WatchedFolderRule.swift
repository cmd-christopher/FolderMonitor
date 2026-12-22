import Foundation

public struct FileFilter: Codable, Hashable, Sendable {
    public static let defaultIgnorePatterns: [String] = [
        ".*",
        "*.tmp",
        "*.part",
        "*.crdownload",
        "*.download",
        "*.bak",
        "*.ocr_tmp*",
        "~*",
        "*SynologyWorkingDirectory*",
        ".DS_Store",
        "Icon?"
    ]

    public var allowedExtensions: [String]
    public var ignoreHiddenFiles: Bool
    public var ignorePatterns: [String]
    public var filenameRegex: String

    public init(
        allowedExtensions: [String] = ["pdf"],
        ignoreHiddenFiles: Bool = true,
        ignorePatterns: [String] = FileFilter.defaultIgnorePatterns,
        filenameRegex: String = ""
    ) {
        self.allowedExtensions = allowedExtensions.map { Self.normalizeExtension($0) }.filter { !$0.isEmpty }
        self.ignoreHiddenFiles = ignoreHiddenFiles
        self.ignorePatterns = ignorePatterns
        self.filenameRegex = filenameRegex
    }

    public static func normalizeExtension(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }

    public func matches(fileURL: URL) -> Bool {
        let name = fileURL.lastPathComponent
        if name.isEmpty { return false }

        // Never process Synology internal working directory items anywhere in the path
        let pathComponents = fileURL.pathComponents
        if pathComponents.contains(where: { $0.contains("SynologyWorkingDirectory") }) {
            return false
        }

        if ignoreHiddenFiles && name.hasPrefix(".") {
            return false
        }

        for pattern in ignorePatterns {
            let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if Self.matchesGlob(name: name, pattern: trimmed) {
                return false
            }
        }

        let normalizedAllowed = allowedExtensions
            .map { Self.normalizeExtension($0) }
            .filter { !$0.isEmpty }

        if !normalizedAllowed.isEmpty {
            let ext = fileURL.pathExtension.lowercased()
            guard normalizedAllowed.contains(ext) else {
                return false
            }
        }

        let trimmedRegex = filenameRegex.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedRegex.isEmpty {
            guard let regex = try? NSRegularExpression(pattern: trimmedRegex, options: [.caseInsensitive]) else {
                return false
            }
            let range = NSRange(name.startIndex..<name.endIndex, in: name)
            if regex.firstMatch(in: name, options: [], range: range) == nil {
                return false
            }
        }

        return true
    }

    public static func matchesGlob(name: String, pattern: String) -> Bool {
        var regexString = "^"
        for ch in pattern {
            switch ch {
            case "*":
                regexString += ".*"
            case "?":
                regexString += "."
            case ".", "+", "(", ")", "|", "^", "$", "{", "}", "[", "]", "\\":
                regexString += "\\\(ch)"
            default:
                regexString.append(ch)
            }
        }
        regexString += "$"

        guard let regex = try? NSRegularExpression(pattern: regexString, options: [.caseInsensitive]) else {
            return false
        }
        let range = NSRange(name.startIndex..<name.endIndex, in: name)
        return regex.firstMatch(in: name, options: [], range: range) != nil
    }
}

public struct WatchedFolderRule: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var folderPath: String
    public var isEnabled: Bool
    public var includeSubfolders: Bool
    public var fileFilter: FileFilter
    public var actions: [FolderAction]

    public init(
        id: UUID = UUID(),
        name: String,
        folderPath: String,
        isEnabled: Bool = true,
        includeSubfolders: Bool = false,
        fileFilter: FileFilter = FileFilter(),
        actions: [FolderAction] = [
            .defaultOCR(),
            .defaultSmartRename(),
            .defaultNotify()
        ]
    ) {
        self.id = id
        self.name = name
        self.folderPath = folderPath
        self.isEnabled = isEnabled
        self.includeSubfolders = includeSubfolders
        self.fileFilter = fileFilter
        self.actions = actions
    }

    public var expandedFolderPath: String {
        (folderPath as NSString).expandingTildeInPath
    }

    public var abbreviatedFolderPath: String {
        (expandedFolderPath as NSString).abbreviatingWithTildeInPath
    }

    public var folderExists: Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: expandedFolderPath, isDirectory: &isDir) && isDir.boolValue
    }

    public static func synologyScannerPreset(
        folderPath: String = ("~/SynologyDrive/Scanner" as NSString).expandingTildeInPath,
        enabled: Bool = true
    ) -> WatchedFolderRule {
        WatchedFolderRule(
            name: "Synology Scanner",
            folderPath: folderPath,
            isEnabled: enabled,
            includeSubfolders: false,
            fileFilter: FileFilter(allowedExtensions: ["pdf"]),
            actions: [
                .defaultOCR(),
                FolderAction(kind: .smartRename(SmartRenameActionConfig(
                    namingFormat: .dateDashTitle,
                    dateSource: .documentDateOrToday,
                    maxFilenameLength: 100,
                    customInstructions: "Use issuer/organization name and clear document type (e.g. Receipt, Statement, Invoice, Policy, EOB, Tax Form, Letter). Never include SSNs, full account numbers, or VINs.",
                    useVisionFallbackIfNoText: true,
                    skipIfAlreadyDated: true
                ))),
                .defaultNotify()
            ]
        )
    }
}

extension FileFilter {
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        allowedExtensions = try c.value(.allowedExtensions, default: allowedExtensions)
        ignoreHiddenFiles = try c.value(.ignoreHiddenFiles, default: ignoreHiddenFiles)
        ignorePatterns = try c.value(.ignorePatterns, default: ignorePatterns)
        filenameRegex = try c.value(.filenameRegex, default: filenameRegex)
    }
}

extension WatchedFolderRule {
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(UUID.self, forKey: .id)
        let name = try c.decode(String.self, forKey: .name)
        let folderPath = try c.decode(String.self, forKey: .folderPath)
        let actions = try c.decode([FolderAction].self, forKey: .actions)
        self.init(id: id, name: name, folderPath: folderPath, actions: actions)
        isEnabled = try c.value(.isEnabled, default: isEnabled)
        includeSubfolders = try c.value(.includeSubfolders, default: includeSubfolders)
        fileFilter = try c.value(.fileFilter, default: fileFilter)
    }
}
