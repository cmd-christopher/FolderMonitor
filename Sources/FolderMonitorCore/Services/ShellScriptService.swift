import Foundation

public struct ShellScriptOutcome: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
    public let timedOut: Bool
}

public enum ShellScriptError: Error, LocalizedError, Sendable {
    case emptyScript
    case timedOut(Int)
    case nonZeroExit(Int32, String)

    public var errorDescription: String? {
        switch self {
        case .emptyScript:
            return "Shell script is empty."
        case .timedOut(let secs):
            return "Shell script timed out after \(secs)s."
        case .nonZeroExit(let code, let output):
            return "Shell script exited with code \(code): \(output.prefix(200))"
        }
    }
}

public struct ShellScriptContext: Sendable {
    public let currentFileURL: URL
    public let originalFileURL: URL
    public let ruleName: String
    public let ocrPerformed: Bool
    public let wasRenamed: Bool

    public init(
        currentFileURL: URL,
        originalFileURL: URL,
        ruleName: String,
        ocrPerformed: Bool,
        wasRenamed: Bool
    ) {
        self.currentFileURL = currentFileURL
        self.originalFileURL = originalFileURL
        self.ruleName = ruleName
        self.ocrPerformed = ocrPerformed
        self.wasRenamed = wasRenamed
    }
}

public struct ShellScriptService: Sendable {
    public let toolPaths: [String]

    public init(toolPaths: [String] = GlobalSettings.defaultToolPaths) {
        self.toolPaths = toolPaths
    }

    public func run(
        config: ShellScriptActionConfig,
        context: ShellScriptContext,
        dryRun: Bool = false
    ) async throws -> ShellScriptOutcome {
        let trimmed = config.script.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ShellScriptError.emptyScript
        }

        if dryRun {
            return ShellScriptOutcome(exitCode: 0, stdout: "(Dry run — script not executed)", stderr: "", timedOut: false)
        }

        let env: [String: String] = [
            "FM_FILE_PATH": context.currentFileURL.path,
            "FM_ORIGINAL_PATH": context.originalFileURL.path,
            "FM_FILE_NAME": context.currentFileURL.lastPathComponent,
            "FM_ORIGINAL_NAME": context.originalFileURL.lastPathComponent,
            "FM_FOLDER_PATH": context.currentFileURL.deletingLastPathComponent().path,
            "FM_RULE_NAME": context.ruleName,
            "FM_OCR_PERFORMED": context.ocrPerformed ? "1" : "0",
            "FM_RENAMED": context.wasRenamed ? "1" : "0"
        ]

        let timeout = max(5, config.timeoutSeconds)
        let result = try await ProcessRunner.run(
            executablePath: "/bin/zsh",
            arguments: ["-c", trimmed, "--", context.currentFileURL.path],
            environmentOverrides: env,
            workingDirectory: context.currentFileURL.deletingLastPathComponent(),
            timeoutSeconds: TimeInterval(timeout),
            toolPaths: toolPaths
        )

        if result.timedOut {
            throw ShellScriptError.timedOut(timeout)
        }

        if result.exitCode != 0 {
            let output = [result.stderr, result.stdout]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty } ?? "(no output)"
            throw ShellScriptError.nonZeroExit(result.exitCode, output)
        }

        return ShellScriptOutcome(
            exitCode: result.exitCode,
            stdout: result.stdout.trimmingCharacters(in: .whitespacesAndNewlines),
            stderr: result.stderr.trimmingCharacters(in: .whitespacesAndNewlines),
            timedOut: false
        )
    }
}
