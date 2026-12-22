import Foundation

public struct ActiveJobInfo: Sendable, Equatable {
    public let ruleID: UUID
    public let ruleName: String
    public let filename: String
    public let startedAt: Date

    public init(ruleID: UUID, ruleName: String, filename: String, startedAt: Date = Date()) {
        self.ruleID = ruleID
        self.ruleName = ruleName
        self.filename = filename
        self.startedAt = startedAt
    }
}

public enum CoordinatorEvent: Sendable {
    case activeJobChanged(ActiveJobInfo?)
    case recordAdded(ActivityRecord)
    case recordUpdated(ActivityRecord)
    case watcherStatusChanged([UUID: Bool])
}

public enum UndoError: Error, LocalizedError, Sendable {
    case recordNotFound
    case alreadyUndone
    case nothingToUndo
    case fileMissing(String)
    case destinationOccupied(String)
    case fileBusy

    public var errorDescription: String? {
        switch self {
        case .recordNotFound: return "Activity record not found."
        case .alreadyUndone: return "This change was already undone."
        case .nothingToUndo: return "This entry has no reversible rename or move."
        case .fileMissing(let path): return "File no longer exists at: \(path)"
        case .destinationOccupied(let path): return "Cannot restore because a file already exists at: \(path)"
        case .fileBusy: return "This file is being processed right now. Try again in a moment."
        }
    }
}

public enum RetryError: Error, LocalizedError, Sendable {
    case recordNotFound
    case ruleDeleted
    case fileMissing(String)
    case alreadyRunning

    public var errorDescription: String? {
        switch self {
        case .recordNotFound: return "Activity record not found."
        case .ruleDeleted: return "The rule for this file was deleted, so it can't be retried."
        case .fileMissing(let path): return "Nothing to retry at: \(path)"
        case .alreadyRunning: return "This file is already queued."
        }
    }
}

private struct QueuedJob {
    let url: URL
    let rule: WatchedFolderRule
    let manual: Bool
    var retryRecordID: UUID?
}

public actor MonitorCoordinator {
    /// Waits before each automatic retry; after the last one the file waits for a manual Retry.
    public static let defaultRetryDelays: [TimeInterval] = [60, 300, 900, 3600, 6 * 3600]

    private let configStore: ConfigStore
    private let historyStore: HistoryStore
    private let stateStore: ProcessedStateStore
    private let customPipelineEngine: PipelineEngine?
    private let notificationService: any NotificationServiceProtocol
    private let onEvent: @Sendable (CoordinatorEvent) -> Void

    private var config: AppConfig
    private var history: [ActivityRecord]
    private var watchers: [UUID: FolderWatcher] = [:]
    private var watcherActiveMap: [UUID: Bool] = [:]
    private var jobQueue: [QueuedJob] = []
    private let retryDelays: [TimeInterval]
    private var retryLoop: Task<Void, Never>?
    /// Set when the settings file existed but could not be read at launch.
    public private(set) var configLoadIssue: String?
    private var isProcessingQueue = false
    private var activeJob: ActiveJobInfo?

    public init(
        paths: AppStoragePaths = AppStoragePaths(),
        pipelineEngine: PipelineEngine? = nil,
        notificationService: any NotificationServiceProtocol = NotificationService(),
        retryDelays: [TimeInterval] = MonitorCoordinator.defaultRetryDelays,
        onEvent: @escaping @Sendable (CoordinatorEvent) -> Void = { _ in }
    ) {
        self.configStore = ConfigStore(paths: paths)
        self.historyStore = HistoryStore(paths: paths)
        self.stateStore = ProcessedStateStore(paths: paths)
        self.customPipelineEngine = pipelineEngine
        self.notificationService = pipelineEngine?.notificationService ?? notificationService
        self.onEvent = onEvent
        self.retryDelays = retryDelays
        self.config = AppConfig()
        self.history = []
    }

    public func bootstrap() async -> (AppConfig, [ActivityRecord]) {
        do {
            config = try await configStore.load()
        } catch {
            config = AppConfig()
            configLoadIssue = error.localizedDescription
        }
        history = await historyStore.load()
        await notificationService.requestAuthorizationIfBundled()
        if let configLoadIssue {
            await notificationService.notify(
                title: "FolderMonitor: Settings problem",
                subtitle: nil,
                body: configLoadIssue,
                sound: true
            )
        }
        await rebuildWatchers()
        startRetryLoopIfNeeded()
        return (config, history)
    }

    public func currentConfig() -> AppConfig { config }
    public func currentHistory() -> [ActivityRecord] { history }
    public func currentActiveJob() -> ActiveJobInfo? { activeJob }
    public func currentWatcherStatuses() -> [UUID: Bool] { watcherActiveMap }

    public func updateConfig(_ newConfig: AppConfig) async throws {
        let removedRuleIDs = Set(config.rules.map(\.id)).subtracting(newConfig.rules.map(\.id))
        config = newConfig
        try await configStore.save(newConfig)
        for id in removedRuleIDs {
            await stateStore.forgetRule(id)
        }
        await rebuildWatchers()
    }

    public func stopAllWatchers() {
        for watcher in watchers.values {
            watcher.stop()
        }
        watchers.removeAll()
        watcherActiveMap.removeAll()
        onEvent(.watcherStatusChanged(watcherActiveMap))
    }

    public func rebuildWatchers() async {
        // Stop existing watchers cleanly
        for watcher in watchers.values {
            watcher.stop()
        }
        watchers.removeAll()
        watcherActiveMap.removeAll()

        let isPaused = config.globalSettings.isPaused
        for rule in config.rules {
            guard rule.isEnabled else {
                // Turning a rule back on starts fresh: whatever is in the folder then is left alone
                await stateStore.resetBaseline(for: rule.id)
                watcherActiveMap[rule.id] = false
                continue
            }

            let expanded = rule.expandedFolderPath
            var isDir: ObjCBool = false
            guard !expanded.isEmpty,
                  FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir),
                  isDir.boolValue else {
                watcherActiveMap[rule.id] = false
                continue
            }

            // Files present when the rule first starts are left alone; later arrivals (even while the app
            // was off or paused) are picked up. Done while paused too, so the starting point is recorded.
            guard await stateStore.captureBaseline(for: rule), !isPaused else {
                watcherActiveMap[rule.id] = false
                continue
            }

            let ruleID = rule.id
            let folderURL = URL(fileURLWithPath: expanded, isDirectory: true)
            let watcher = FolderWatcher(
                folderURL: folderURL,
                includeSubfolders: rule.includeSubfolders,
                fallbackScanInterval: 10.0
            ) { [weak self] candidateURLs in
                guard let self else { return }
                Task {
                    await self.handleDetectedCandidates(urls: candidateURLs, ruleID: ruleID)
                }
            }
            watcher.start()
            watcher.triggerRescan()
            watchers[rule.id] = watcher
            watcherActiveMap[rule.id] = true
        }

        onEvent(.watcherStatusChanged(watcherActiveMap))
    }

    /// Manually queues all matching files currently inside a watched folder (for the "Process Existing Files" button).
    public func processExistingFiles(ruleID: UUID) async -> Int {
        guard let rule = config.rules.first(where: { $0.id == ruleID }) else { return 0 }
        let folderURL = URL(fileURLWithPath: rule.expandedFolderPath, isDirectory: true)
        let fm = FileManager.default
        guard fm.fileExists(atPath: folderURL.path) else { return 0 }

        let options: FileManager.DirectoryEnumerationOptions = rule.includeSubfolders
            ? [.skipsPackageDescendants]
            : [.skipsSubdirectoryDescendants, .skipsPackageDescendants]

        guard let enumerator = fm.enumerator(
            at: folderURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: options
        ) else { return 0 }

        var matched: [URL] = []
        while let url = enumerator.nextObject() as? URL {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            if rule.fileFilter.matches(fileURL: url) {
                matched.append(url.resolvingSymlinksInPath().standardizedFileURL)
            }
        }

        matched.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

        var queuedCount = 0
        for url in matched {
            if await stateStore.markInFlight(url: url) {
                jobQueue.append(QueuedJob(url: url, rule: rule, manual: true))
                queuedCount += 1
            }
        }

        startQueueProcessingIfNeeded()
        return queuedCount
    }

    /// Runs a rule against a single file (supports dry-run preview in Settings without modifying files or state).
    public func testRuleOnFile(url: URL, rule: WatchedFolderRule, dryRun: Bool = true) async -> ActivityRecord {
        let engine = makeEngineForCurrentSettings()
        let record = await engine.execute(
            fileURL: url,
            rule: rule,
            globalSettings: config.globalSettings,
            dryRun: dryRun,
            onBeforeFileMutation: { [stateStore] urls in
                await stateStore.suppressMutation(urls: urls)
            }
        )
        if !dryRun {
            await stateStore.markProcessed(
                finalURL: URL(fileURLWithPath: record.currentPath),
                originalURL: url,
                ruleID: rule.id
            )
            await appendHistoryRecord(record)
        }
        return record
    }

    /// Reverts rename/move transforms recorded on an ActivityRecord in reverse order.
    public func undoRecord(id: UUID) async throws -> ActivityRecord {
        guard let idx = history.firstIndex(where: { $0.id == id }) else {
            throw UndoError.recordNotFound
        }
        var record = history[idx]
        guard record.undoneAt == nil else {
            throw UndoError.alreadyUndone
        }
        let reversible = record.transforms.filter { $0.kind == .rename || $0.kind == .move }
        guard !reversible.isEmpty, record.currentPath != record.originalPath else {
            throw UndoError.nothingToUndo
        }

        guard await !stateStore.isInFlight(url: URL(fileURLWithPath: record.currentPath)) else {
            throw UndoError.fileBusy
        }

        let fm = FileManager.default
        guard fm.fileExists(atPath: record.currentPath) else {
            throw UndoError.fileMissing(record.currentPath)
        }
        guard !fm.fileExists(atPath: record.originalPath) else {
            throw UndoError.destinationOccupied(record.originalPath)
        }

        let currentURL = URL(fileURLWithPath: record.currentPath)
        let originalURL = URL(fileURLWithPath: record.originalPath)

        // Ensure parent directory still exists
        let parentDir = originalURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: parentDir.path) {
            try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }

        // Suppress FSEvents BEFORE restoring so watcher does not re-trigger on the restored file!
        await stateStore.suppressMutation(urls: [currentURL, originalURL], ttlSeconds: 45)
        try fm.moveItem(at: currentURL, to: originalURL)
        await stateStore.markProcessed(finalURL: originalURL, originalURL: currentURL, ruleID: record.ruleID)

        record.undoneAt = Date()
        record.nextRetryAt = nil
        record.currentPath = originalURL.path
        record.summary = "Undone — restored to \(originalURL.lastPathComponent)"
        await replaceHistoryRecord(record)
        return record
    }

    public func clearHistory() async {
        // Entries still waiting for a retry stay, otherwise those files would be silently forgotten
        history.removeAll { $0.nextRetryAt == nil }
        try? await historyStore.save(history)
    }

    // MARK: - Internal Event Handling

    private func handleDetectedCandidates(urls: [URL], ruleID: UUID) async {
        guard !config.globalSettings.isPaused else { return }
        guard let rule = config.rules.first(where: { $0.id == ruleID && $0.isEnabled }) else { return }

        for url in urls {
            guard rule.fileFilter.matches(fileURL: url) else { continue }
            guard await stateStore.shouldAutoProcess(url: url, ruleID: ruleID) else { continue }
            guard await stateStore.markInFlight(url: url) else { continue }
            jobQueue.append(QueuedJob(url: url, rule: rule, manual: false))
        }

        startQueueProcessingIfNeeded()
    }

    private func startQueueProcessingIfNeeded() {
        guard !isProcessingQueue else { return }
        isProcessingQueue = true
        Task {
            await self.drainQueue()
        }
    }

    private func drainQueue() async {
        while !jobQueue.isEmpty {
            let job = jobQueue.removeFirst()

            // Refresh latest rule config in case user edited it while queued
            let latestRule = config.rules.first(where: { $0.id == job.rule.id }) ?? job.rule
            if !job.manual && (config.globalSettings.isPaused || !latestRule.isEnabled) {
                await stateStore.clearInFlight(urls: [job.url])
                continue
            }

            let jobInfo = ActiveJobInfo(
                ruleID: latestRule.id,
                ruleName: latestRule.name,
                filename: job.url.lastPathComponent
            )
            activeJob = jobInfo
            onEvent(.activeJobChanged(jobInfo))

            // Wait for Synology Drive / scanner to finish writing the file (skip long wait on manual existing runs)
            if !job.manual || job.retryRecordID != nil {
                let checker = FileStabilityChecker(
                    stabilityWaitSeconds: config.globalSettings.stabilityWaitSeconds,
                    maxWaitSeconds: config.globalSettings.stabilityMaxWaitSeconds
                )
                let stability = await checker.waitUntilStable(fileURL: job.url)
                switch stability {
                case .ready:
                    break
                case .vanished:
                    await stateStore.clearInFlight(urls: [job.url])
                    if let id = job.retryRecordID {
                        await handleMissingRetryFile(recordID: id)
                    }
                    continue
                case .cancelled:
                    await stateStore.clearInFlight(urls: [job.url])
                    continue
                case .timedOut(let msg):
                    let failed = ActivityRecord(
                        finishedAt: Date(),
                        ruleID: latestRule.id,
                        ruleName: latestRule.name,
                        originalPath: job.url.path,
                        currentPath: job.url.path,
                        status: .failed,
                        summary: msg
                    )
                    await finish(job: job, record: failed, canAutoRetry: true)
                    continue
                }
            }

            let engine = makeEngineForCurrentSettings()
            let record = await engine.execute(
                fileURL: job.url,
                rule: ruleForExecution(latestRule, job: job),
                globalSettings: config.globalSettings,
                dryRun: false,
                onBeforeFileMutation: { [stateStore] urls in
                    await stateStore.suppressMutation(urls: urls, ttlSeconds: 45)
                }
            )
            await finish(
                job: job,
                record: record,
                canAutoRetry: Self.isSafeToRepeat(record: record, rule: latestRule)
            )
        }

        activeJob = nil
        isProcessingQueue = false
        onEvent(.activeJobChanged(nil))
    }

    // MARK: - Completion & Retries

    private func finish(job: QueuedJob, record: ActivityRecord, canAutoRetry: Bool) async {
        var record = record
        let finalURL = URL(fileURLWithPath: record.currentPath)
        await stateStore.suppressMutation(urls: [job.url, finalURL], ttlSeconds: 30)
        await stateStore.markProcessed(finalURL: finalURL, originalURL: job.url, ruleID: record.ruleID)

        let previous = job.retryRecordID.flatMap { id in history.first(where: { $0.id == id }) }
        if record.status == .failed {
            let retriesMade = (previous != nil && !job.manual) ? (previous?.retryCount ?? 0) + 1 : 0
            record.retryCount = retriesMade
            if canAutoRetry && retriesMade < retryDelays.count {
                record.nextRetryAt = Date().addingTimeInterval(retryDelays[retriesMade])
            }
        }

        if let previous {
            // Keep one entry per file, with its full path history so Undo still restores the original name
            record.id = previous.id
            record.originalPath = previous.originalPath
            record.transforms = previous.transforms + record.transforms
            await replaceHistoryRecord(record)
        } else {
            // This run supersedes any retry still scheduled for the same file
            for var stale in history where stale.nextRetryAt != nil && stale.currentPath == job.url.path {
                stale.nextRetryAt = nil
                await replaceHistoryRecord(stale)
            }
            await appendHistoryRecord(record)
        }
        await stateStore.clearInFlight(urls: [job.url, finalURL])
    }

    /// Steps that repeat cleanly can be retried unattended; scripts and copies might have side effects twice.
    private static func isSafeToRepeat(record: ActivityRecord, rule: WatchedFolderRule) -> Bool {
        let steps = rule.actions.filter { action in
            if case .notify = action.kind { return false }
            return action.isEnabled
        }
        return !steps.prefix(record.stepResults.count).contains { action in
            switch action.kind {
            case .runShellScript: return true
            case .moveOrCopy(let cfg): return cfg.mode == .copy
            default: return false
            }
        }
    }

    /// Notify on the first failure and when giving up, not on every automatic attempt in between.
    private func ruleForExecution(_ rule: WatchedFolderRule, job: QueuedJob) -> WatchedFolderRule {
        guard !job.manual, let id = job.retryRecordID,
              let previous = history.first(where: { $0.id == id }),
              (previous.retryCount ?? 0) + 1 < retryDelays.count else { return rule }
        var quiet = rule
        for index in quiet.actions.indices {
            if case .notify(var cfg) = quiet.actions[index].kind {
                cfg.notifyOnError = false
                quiet.actions[index].kind = .notify(cfg)
            }
        }
        return quiet
    }

    private func handleMissingRetryFile(recordID: UUID) async {
        guard var record = history.first(where: { $0.id == recordID }) else { return }
        let folder = URL(fileURLWithPath: record.currentPath).deletingLastPathComponent().path
        if FileManager.default.fileExists(atPath: folder) {
            record.nextRetryAt = nil
            record.summary = "File is no longer at \(record.currentPath), so it was not retried."
        } else {
            // The whole folder is missing, most likely an unmounted share: try again later
            record.nextRetryAt = Date().addingTimeInterval(retryDelays.last ?? 900)
        }
        await replaceHistoryRecord(record)
    }

    private func startRetryLoopIfNeeded() {
        guard retryLoop == nil else { return }
        retryLoop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.processDueRetries()
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                if self == nil { return }
            }
        }
    }

    /// Queues failed files whose retry time has come.
    func processDueRetries(now: Date = Date()) async {
        guard !config.globalSettings.isPaused else { return }
        let due = history.filter { ($0.nextRetryAt ?? .distantFuture) <= now }
        for var record in due {
            guard let rule = config.rules.first(where: { $0.id == record.ruleID }) else {
                record.nextRetryAt = nil
                await replaceHistoryRecord(record)
                continue
            }
            guard rule.isEnabled else { continue }
            await enqueueRetry(of: record, rule: rule, manual: false)
        }
        startQueueProcessingIfNeeded()
    }

    /// Runs a failed job again now, regardless of any scheduled retry.
    public func retryRecord(id: UUID) async throws {
        guard let record = history.first(where: { $0.id == id }) else { throw RetryError.recordNotFound }
        guard let rule = config.rules.first(where: { $0.id == record.ruleID }) else { throw RetryError.ruleDeleted }
        guard record.canRetry else { throw RetryError.fileMissing(record.currentPath) }
        guard await enqueueRetry(of: record, rule: rule, manual: true) else { throw RetryError.alreadyRunning }
        startQueueProcessingIfNeeded()
    }

    @discardableResult
    private func enqueueRetry(of record: ActivityRecord, rule: WatchedFolderRule, manual: Bool) async -> Bool {
        let url = URL(fileURLWithPath: record.currentPath)
        guard await stateStore.markInFlight(url: url) else { return false }
        jobQueue.append(QueuedJob(url: url, rule: rule, manual: manual, retryRecordID: record.id))
        return true
    }

    private func replaceHistoryRecord(_ record: ActivityRecord) async {
        guard let idx = history.firstIndex(where: { $0.id == record.id }) else {
            await appendHistoryRecord(record)
            return
        }
        history[idx] = record
        try? await historyStore.save(history)
        onEvent(.recordUpdated(record))
    }

    private func makeEngineForCurrentSettings() -> PipelineEngine {
        if let customPipelineEngine {
            return customPipelineEngine
        }
        let paths = config.globalSettings.customToolPaths
        return PipelineEngine(
            ocrService: OCRService(toolPaths: paths),
            smartRenameService: SmartRenameService(
                ollamaClient: OllamaClient(),
                textExtractor: PDFTextExtractor(toolPaths: paths)
            ),
            moveCopyService: MoveCopyService(),
            shellScriptService: ShellScriptService(toolPaths: paths),
            notificationService: notificationService
        )
    }

    private func appendHistoryRecord(_ record: ActivityRecord) async {
        history.insert(record, at: 0)
        if history.count > 500 {
            history = Array(history.prefix(500))
        }
        try? await historyStore.save(history)
        onEvent(.recordAdded(record))
    }
}
