import Foundation

public enum PDFOutputType: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case pdf = "pdf"
    case pdfa = "pdfa"
    case pdfa1 = "pdfa-1"
    case pdfa2 = "pdfa-2"
    case pdfa3 = "pdfa-3"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .pdf: return "Standard PDF"
        case .pdfa: return "PDF/A (Default)"
        case .pdfa1: return "PDF/A-1"
        case .pdfa2: return "PDF/A-2"
        case .pdfa3: return "PDF/A-3"
        }
    }
}

public struct OCRActionConfig: Codable, Hashable, Sendable {
    public var skipIfHasText: Bool
    public var minCharsPerPage: Int
    public var deskew: Bool
    public var rotatePages: Bool
    public var keepBackup: Bool
    public var outputType: PDFOutputType
    public var forceOCR: Bool

    public init(
        skipIfHasText: Bool = true,
        minCharsPerPage: Int = 5,
        deskew: Bool = true,
        rotatePages: Bool = true,
        keepBackup: Bool = false,
        outputType: PDFOutputType = .pdf,
        forceOCR: Bool = false
    ) {
        self.skipIfHasText = skipIfHasText
        self.minCharsPerPage = minCharsPerPage
        self.deskew = deskew
        self.rotatePages = rotatePages
        self.keepBackup = keepBackup
        self.outputType = outputType
        self.forceOCR = forceOCR
    }
}

public enum NamingFormat: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case dateDashTitle = "date_dash_title"
    case dateUnderscoreTitle = "date_underscore_title"
    case titleOnly = "title_only"
    case custom = "custom"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .dateDashTitle: return "YYYY-MM-DD - Title"
        case .dateUnderscoreTitle: return "YYYY-MM-DD_Title"
        case .titleOnly: return "Title Only"
        case .custom: return "Custom Template"
        }
    }

    public var exampleFilename: String {
        switch self {
        case .dateDashTitle: return "2026-12-17 - State Farm Auto Policy.pdf"
        case .dateUnderscoreTitle: return "2026-12-17_State_Farm_Auto_Policy.pdf"
        case .titleOnly: return "State Farm Auto Policy.pdf"
        case .custom: return "Uses {date} and {title} placeholders"
        }
    }
}

public enum DateSource: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case documentDateOrToday = "document_or_today"
    case documentDateOrFileDate = "document_or_file"
    case alwaysToday = "always_today"
    case alwaysFileDate = "always_file"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .documentDateOrToday: return "Document date (fallback: today)"
        case .documentDateOrFileDate: return "Document date (fallback: file date)"
        case .alwaysToday: return "Always today's date"
        case .alwaysFileDate: return "Always file's creation date"
        }
    }
}

public struct SmartRenameActionConfig: Codable, Hashable, Sendable {
    public var modelOverride: String?
    public var namingFormat: NamingFormat
    public var customFormatTemplate: String
    public var dateSource: DateSource
    public var maxFilenameLength: Int
    public var customInstructions: String
    public var useVisionFallbackIfNoText: Bool
    public var skipIfAlreadyDated: Bool
    public var maxPagesToInspect: Int

    public init(
        modelOverride: String? = nil,
        namingFormat: NamingFormat = .dateDashTitle,
        customFormatTemplate: String = "{date} - {title}",
        dateSource: DateSource = .documentDateOrToday,
        maxFilenameLength: Int = 100,
        customInstructions: String = "",
        useVisionFallbackIfNoText: Bool = true,
        skipIfAlreadyDated: Bool = true,
        maxPagesToInspect: Int = 5
    ) {
        self.modelOverride = modelOverride
        self.namingFormat = namingFormat
        self.customFormatTemplate = customFormatTemplate
        self.dateSource = dateSource
        self.maxFilenameLength = maxFilenameLength
        self.customInstructions = customInstructions
        self.useVisionFallbackIfNoText = useVisionFallbackIfNoText
        self.skipIfAlreadyDated = skipIfAlreadyDated
        self.maxPagesToInspect = maxPagesToInspect
    }
}

public enum TransferMode: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case move = "move"
    case copy = "copy"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .move: return "Move"
        case .copy: return "Copy"
        }
    }
}

public enum ConflictPolicy: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case renameWithNumber = "rename"
    case skip = "skip"
    case overwrite = "overwrite"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .renameWithNumber: return "Keep both (append number)"
        case .skip: return "Skip if exists"
        case .overwrite: return "Overwrite existing"
        }
    }
}

public struct MoveCopyActionConfig: Codable, Hashable, Sendable {
    public var mode: TransferMode
    public var destinationFolder: String
    public var conflictPolicy: ConflictPolicy
    public var createDestinationIfMissing: Bool

    public init(
        mode: TransferMode = .move,
        destinationFolder: String = "",
        conflictPolicy: ConflictPolicy = .renameWithNumber,
        createDestinationIfMissing: Bool = false
    ) {
        self.mode = mode
        self.destinationFolder = destinationFolder
        self.conflictPolicy = conflictPolicy
        self.createDestinationIfMissing = createDestinationIfMissing
    }
}

public struct ShellScriptActionConfig: Codable, Hashable, Sendable {
    public var script: String
    public var timeoutSeconds: Int
    public var continueOnError: Bool

    public init(
        script: String = "#!/bin/zsh\n# File path is passed as \"$1\" and $FM_FILE_PATH\necho \"Processed: $FM_FILE_NAME\"\n",
        timeoutSeconds: Int = 60,
        continueOnError: Bool = false
    ) {
        self.script = script
        self.timeoutSeconds = timeoutSeconds
        self.continueOnError = continueOnError
    }
}

public struct NotifyActionConfig: Codable, Hashable, Sendable {
    public var notifyOnSuccess: Bool
    public var notifyOnError: Bool
    public var playSound: Bool

    public init(
        notifyOnSuccess: Bool = true,
        notifyOnError: Bool = true,
        playSound: Bool = true
    ) {
        self.notifyOnSuccess = notifyOnSuccess
        self.notifyOnError = notifyOnError
        self.playSound = playSound
    }
}

public enum FolderActionKind: Codable, Hashable, Sendable {
    case ocrPDF(OCRActionConfig)
    case smartRename(SmartRenameActionConfig)
    case moveOrCopy(MoveCopyActionConfig)
    case runShellScript(ShellScriptActionConfig)
    case notify(NotifyActionConfig)

    public var title: String {
        switch self {
        case .ocrPDF: return "OCR PDF (if needed)"
        case .smartRename: return "Smart Rename with Ollama"
        case .moveOrCopy(let cfg): return cfg.mode == .move ? "Move File" : "Copy File"
        case .runShellScript: return "Run Shell Script"
        case .notify: return "macOS Notification"
        }
    }

    public var systemImage: String {
        switch self {
        case .ocrPDF: return "doc.text.viewfinder"
        case .smartRename: return "sparkles"
        case .moveOrCopy(let cfg): return cfg.mode == .move ? "folder.badge.plus" : "doc.on.doc"
        case .runShellScript: return "terminal"
        case .notify: return "bell.badge"
        }
    }

    public var subtitleSummary: String {
        switch self {
        case .ocrPDF(let cfg):
            var parts: [String] = []
            parts.append(cfg.forceOCR ? "Force OCR" : (cfg.skipIfHasText ? "Skip if searchable" : "Always OCR"))
            if cfg.deskew { parts.append("deskew") }
            if cfg.rotatePages { parts.append("auto-rotate") }
            return parts.joined(separator: " · ")
        case .smartRename(let cfg):
            let modelText = cfg.modelOverride.flatMap { $0.isEmpty ? nil : $0 } ?? "Default model"
            return "\(cfg.namingFormat.displayName) · \(modelText)"
        case .moveOrCopy(let cfg):
            if cfg.destinationFolder.isEmpty {
                return "No destination chosen"
            }
            let display = (cfg.destinationFolder as NSString).abbreviatingWithTildeInPath
            return "\(cfg.mode.displayName) → \(display)"
        case .runShellScript(let cfg):
            let firstNonComment = cfg.script
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty && !$0.hasPrefix("#") } ?? "Custom shell command"
            return firstNonComment
        case .notify(let cfg):
            switch (cfg.notifyOnSuccess, cfg.notifyOnError) {
            case (true, true): return "On completion & errors"
            case (true, false): return "On completion only"
            case (false, true): return "On errors only"
            case (false, false): return "Muted"
            }
        }
    }
}

public struct FolderAction: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var isEnabled: Bool
    public var kind: FolderActionKind

    public init(id: UUID = UUID(), isEnabled: Bool = true, kind: FolderActionKind) {
        self.id = id
        self.isEnabled = isEnabled
        self.kind = kind
    }

    public static func defaultOCR() -> FolderAction {
        FolderAction(kind: .ocrPDF(OCRActionConfig()))
    }

    public static func defaultSmartRename() -> FolderAction {
        FolderAction(kind: .smartRename(SmartRenameActionConfig()))
    }

    public static func defaultMoveOrCopy() -> FolderAction {
        FolderAction(kind: .moveOrCopy(MoveCopyActionConfig()))
    }

    public static func defaultShellScript() -> FolderAction {
        FolderAction(kind: .runShellScript(ShellScriptActionConfig()))
    }

    public static func defaultNotify() -> FolderAction {
        FolderAction(kind: .notify(NotifyActionConfig()))
    }
}

extension OCRActionConfig {
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        skipIfHasText = try c.value(.skipIfHasText, default: skipIfHasText)
        minCharsPerPage = try c.value(.minCharsPerPage, default: minCharsPerPage)
        deskew = try c.value(.deskew, default: deskew)
        rotatePages = try c.value(.rotatePages, default: rotatePages)
        keepBackup = try c.value(.keepBackup, default: keepBackup)
        outputType = try c.value(.outputType, default: outputType)
        forceOCR = try c.value(.forceOCR, default: forceOCR)
    }
}

extension SmartRenameActionConfig {
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        modelOverride = try c.decodeIfPresent(String.self, forKey: .modelOverride)
        namingFormat = try c.value(.namingFormat, default: namingFormat)
        customFormatTemplate = try c.value(.customFormatTemplate, default: customFormatTemplate)
        dateSource = try c.value(.dateSource, default: dateSource)
        maxFilenameLength = try c.value(.maxFilenameLength, default: maxFilenameLength)
        customInstructions = try c.value(.customInstructions, default: customInstructions)
        useVisionFallbackIfNoText = try c.value(.useVisionFallbackIfNoText, default: useVisionFallbackIfNoText)
        skipIfAlreadyDated = try c.value(.skipIfAlreadyDated, default: skipIfAlreadyDated)
        maxPagesToInspect = try c.value(.maxPagesToInspect, default: maxPagesToInspect)
    }
}

extension MoveCopyActionConfig {
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        mode = try c.value(.mode, default: mode)
        destinationFolder = try c.value(.destinationFolder, default: destinationFolder)
        conflictPolicy = try c.value(.conflictPolicy, default: conflictPolicy)
        createDestinationIfMissing = try c.value(.createDestinationIfMissing, default: createDestinationIfMissing)
    }
}

extension ShellScriptActionConfig {
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        script = try c.value(.script, default: script)
        timeoutSeconds = try c.value(.timeoutSeconds, default: timeoutSeconds)
        continueOnError = try c.value(.continueOnError, default: continueOnError)
    }
}

extension NotifyActionConfig {
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        notifyOnSuccess = try c.value(.notifyOnSuccess, default: notifyOnSuccess)
        notifyOnError = try c.value(.notifyOnError, default: notifyOnError)
        playSound = try c.value(.playSound, default: playSound)
    }
}
