import Foundation

public struct ProcessResult: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
    public let timedOut: Bool

    public init(exitCode: Int32, stdout: String, stderr: String, timedOut: Bool) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
    }
}

public enum ProcessRunnerError: Error, LocalizedError, Sendable {
    case launchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .launchFailed(let msg): return msg
        }
    }
}

private final class LockedDataBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) {
        lock.lock()
        data.append(chunk)
        lock.unlock()
    }

    func snapshot() -> Data {
        lock.lock()
        let copy = data
        lock.unlock()
        return copy
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func setTrue() {
        lock.lock()
        value = true
        lock.unlock()
    }

    func get() -> Bool {
        lock.lock()
        let current = value
        lock.unlock()
        return current
    }
}

public enum ProcessRunner {
    public static func run(
        executablePath: String,
        arguments: [String],
        environmentOverrides: [String: String] = [:],
        workingDirectory: URL? = nil,
        timeoutSeconds: TimeInterval = 120,
        toolPaths: [String] = GlobalSettings.defaultToolPaths
    ) async throws -> ProcessResult {
        try await withCheckedThrowingContinuation { continuation in
            let queue = DispatchQueue(label: "com.foldermonitor.processrunner", qos: .userInitiated)
            queue.async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executablePath)
                process.arguments = arguments
                if let workingDirectory {
                    process.currentDirectoryURL = workingDirectory
                }

                var env = ProcessInfo.processInfo.environment
                let locator = ToolLocator(searchPaths: toolPaths)
                env["PATH"] = locator.combinedPATH()
                for (k, v) in environmentOverrides {
                    env[k] = v
                }
                process.environment = env

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                let stdoutBuffer = LockedDataBuffer()
                let stderrBuffer = LockedDataBuffer()

                stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if !chunk.isEmpty {
                        stdoutBuffer.append(chunk)
                    }
                }
                stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if !chunk.isEmpty {
                        stderrBuffer.append(chunk)
                    }
                }

                let timedOutFlag = LockedFlag()
                let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
                timer.schedule(deadline: .now() + max(1.0, timeoutSeconds))
                timer.setEventHandler {
                    if process.isRunning {
                        timedOutFlag.setTrue()
                        process.terminate()
                        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2.0) {
                            if process.isRunning {
                                kill(process.processIdentifier, SIGKILL)
                            }
                        }
                    }
                }

                do {
                    try process.run()
                    timer.resume()
                    process.waitUntilExit()
                    timer.cancel()

                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil

                    let remainingOut = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    if !remainingOut.isEmpty { stdoutBuffer.append(remainingOut) }
                    let remainingErr = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    if !remainingErr.isEmpty { stderrBuffer.append(remainingErr) }

                    let outString = String(data: stdoutBuffer.snapshot(), encoding: .utf8) ?? ""
                    let errString = String(data: stderrBuffer.snapshot(), encoding: .utf8) ?? ""

                    continuation.resume(returning: ProcessResult(
                        exitCode: process.terminationStatus,
                        stdout: outString,
                        stderr: errString,
                        timedOut: timedOutFlag.get()
                    ))
                } catch {
                    timer.cancel()
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(throwing: ProcessRunnerError.launchFailed("Failed to launch \(executablePath): \(error.localizedDescription)"))
                }
            }
        }
    }
}
