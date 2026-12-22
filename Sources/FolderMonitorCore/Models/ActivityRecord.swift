import Foundation

public enum JobStatus: String, Codable, Hashable, Sendable {
    case running
    case completed
    case completedWithWarnings
    case skipped
    case failed

    public var displayName: String {
        switch self {
        case .running: return "Running"
        case .completed: return "Completed"
        case .completedWithWarnings: return "Completed with warnings"
        case .skipped: return "Skipped"
        case .failed: return "Failed"
        }
    }
}

public enum StepStatus: String, Codable, Hashable, Sendable {
    case succeeded
    case skipped
    case failed
}

public struct ActionStepResult: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var actionTitle: String
    public var status: StepStatus
    public var summary: String
    public var details: String?
    public var durationSeconds: Double

    public init(
        id: UUID = UUID(),
        actionTitle: String,
        status: StepStatus,
        summary: String,
        details: String? = nil,
        durationSeconds: Double = 0
    ) {
        self.id = id
        self.actionTitle = actionTitle
        self.status = status
        self.summary = summary
        self.details = details
        self.durationSeconds = durationSeconds
    }
}

public enum FileTransformKind: String, Codable, Hashable, Sendable {
    case rename
    case move
    case copy
}

public struct FileTransformRecord: Codable, Hashable, Sendable {
    public var kind: FileTransformKind
    public var fromPath: String
    public var toPath: String

    public init(kind: FileTransformKind, fromPath: String, toPath: String) {
        self.kind = kind
        self.fromPath = fromPath
        self.toPath = toPath
    }
}

public struct ActivityRecord: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var startedAt: Date
    public var finishedAt: Date?
    public var ruleID: UUID
    public var ruleName: String
    public var originalPath: String
    public var currentPath: String
    public var status: JobStatus
    public var summary: String
    public var stepResults: [ActionStepResult]
    public var transforms: [FileTransformRecord]
    public var undoneAt: Date?
    public var isDryRun: Bool
    /// Automatic retries already made for a failed job.
    public var retryCount: Int?
    /// When a failed job will next be retried automatically; nil if no retry is scheduled.
    public var nextRetryAt: Date?

    public init(
        id: UUID = UUID(),
        startedAt: Date = Date(),
        finishedAt: Date? = nil,
        ruleID: UUID,
        ruleName: String,
        originalPath: String,
        currentPath: String? = nil,
        status: JobStatus = .running,
        summary: String = "Processing...",
        stepResults: [ActionStepResult] = [],
        transforms: [FileTransformRecord] = [],
        undoneAt: Date? = nil,
        isDryRun: Bool = false
    ) {
        self.id = id
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.ruleID = ruleID
        self.ruleName = ruleName
        self.originalPath = originalPath
        self.currentPath = currentPath ?? originalPath
        self.status = status
        self.summary = summary
        self.stepResults = stepResults
        self.transforms = transforms
        self.undoneAt = undoneAt
        self.isDryRun = isDryRun
    }

    public var originalFilename: String {
        URL(fileURLWithPath: originalPath).lastPathComponent
    }

    public var currentFilename: String {
        URL(fileURLWithPath: currentPath).lastPathComponent
    }

    public var wasRenamed: Bool {
        transforms.contains { $0.kind == .rename }
    }

    public var wasMoved: Bool {
        transforms.contains { $0.kind == .move }
    }

    public var canRetry: Bool {
        status == .failed && !isDryRun && undoneAt == nil && FileManager.default.fileExists(atPath: currentPath)
    }

    public var canUndoPathChange: Bool {
        guard !isDryRun, undoneAt == nil, currentPath != originalPath else { return false }
        let hasReversible = transforms.contains { $0.kind == .rename || $0.kind == .move }
        guard hasReversible else { return false }
        return FileManager.default.fileExists(atPath: currentPath)
    }
}
