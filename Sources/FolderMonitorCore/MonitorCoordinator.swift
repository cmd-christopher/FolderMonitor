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

    public var errorDescription: String? {
        switch self {
        case .recordNotFound: return "Activity record not found."
        case .alreadyUndone: return "This change was already undone."
        case .nothingToUndo: return "This entry has no reversible rename or move."
        case .fileMissing(let path): return "File no longer exists at: \(path)"
        case .destinationOccupied(let path): return "Cannot restore because a file already exists at: \(path)"
        }
    }
}

public actor MonitorCoordinator {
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
    private var jobQueue: [(url: URL, rule: WatchedFolderRule, manual: Bool)] = []
    private var isProcessingQueue = false
    private var activeJob: ActiveJobInfo?

    public init(
        paths: AppStoragePaths = AppStoragePaths(),
        pipelineEngine: PipelineEngine? = nil,
        notificationService: any NotificationServiceProtocol = NotificationService(),
        onEvent: @escaping @Sendable (CoordinatorEvent) -> Void = { _ in }
    ) {
        self.configStore = ConfigStore(paths: paths)
        self.historyStore = HistoryStore(paths: paths)
        self.stateStore = ProcessedStateStore(paths: paths)
        self.customPipelineEngine = pipelineEngine
        self.notificationService = pipelineEngine?.notificationService ?? notificationService
        self.onEvent = onEvent
        self.config = AppConfig()
        self.history = []
    }

    public func bootstrap() async -> (AppConfig, [ActivityRecord]) {
        do {
            config = try await configStore.load()
        } catch {
            config = AppConfig()
        }
        history = await historyStore.load()
        await notificationService.requestAuthorizationIfBundled()
        await rebuildWatchers()
        return (config, history)
    }

    public func currentConfig() -> AppConfig { config }
    public func currentHistory() -> [ActivityRecord] { history }
    public func currentActiveJob() -> ActiveJobInfo? { activeJob }
    public func currentWatcherStatuses() -> [UUID: Bool] { watcherActiveMap }

    public func updateConfig(_ newConfig: AppConfig) async throws {
        config = newConfig
        try await configStore.save(newConfig)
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

        guard !config.globalSettings.isPaused else {
            onEvent(.watcherStatusChanged(watcherActiveMap))
            return
        }

        for rule in config.rules {
            guard rule.isEnabled else {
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

            // Capture baseline of existing files so we ONLY auto-process newly arriving files
            await stateStore.captureBaseline(for: rule)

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
                jobQueue.append((url: url, rule: rule, manual: true))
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
        await stateStore.markProcessed(urls: [originalURL], ruleID: record.ruleID)

        record.undoneAt = Date()
        record.currentPath = originalURL.path
        record.summary = "Undone — restored to \(originalURL.lastPathComponent)"
        history[idx] = record
        try? await historyStore.save(history)
        onEvent(.recordUpdated(record))
        return record
    }

    public func clearHistory() async {
        history.removeAll()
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
            jobQueue.append((url: url, rule: rule, manual: false))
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
            let item = jobQueue.removeFirst()

            // Refresh latest rule config in case user edited it while queued
            let latestRule = config.rules.first(where: { $0.id == item.rule.id }) ?? item.rule
            if !item.manual && (config.globalSettings.isPaused || !latestRule.isEnabled) {
                await stateStore.clearInFlight(urls: [item.url])
                continue
            }

            let jobInfo = ActiveJobInfo(
                ruleID: latestRule.id,
                ruleName: latestRule.name,
                filename: item.url.lastPathComponent
            )
            activeJob = jobInfo
            onEvent(.activeJobChanged(jobInfo))

            // Wait for Synology Drive / scanner to finish writing the file (skip long wait on manual existing runs)
            if !item.manual {
                let checker = FileStabilityChecker(
                    stabilityWaitSeconds: config.globalSettings.stabilityWaitSeconds,
                    maxWaitSeconds: config.globalSettings.stabilityMaxWaitSeconds
                )
                let stability = await checker.waitUntilStable(fileURL: item.url)
                switch stability {
                case .ready:
                    break
                case .vanished, .cancelled:
                    await stateStore.clearInFlight(urls: [item.url])
                    continue
                case .timedOut(let msg):
                    let failed = ActivityRecord(
                        finishedAt: Date(),
                        ruleID: latestRule.id,
                        ruleName: latestRule.name,
                        originalPath: item.url.path,
                        currentPath: item.url.path,
                        status: .failed,
                        summary: msg
                    )
                    await appendHistoryRecord(failed)
                    await stateStore.clearInFlight(urls: [item.url])
                    continue
                }
            }

            let engine = makeEngineForCurrentSettings()
            let record = await engine.execute(
                fileURL: item.url,
                rule: latestRule,
                globalSettings: config.globalSettings,
                dryRun: false,
                onBeforeFileMutation: { [stateStore] urls in
                    await stateStore.suppressMutation(urls: urls, ttlSeconds: 45)
                }
            )

            let finalURL = URL(fileURLWithPath: record.currentPath)
            await stateStore.suppressMutation(urls: [item.url, finalURL], ttlSeconds: 30)
            await stateStore.markProcessed(urls: [item.url, finalURL], ruleID: latestRule.id)
            await stateStore.clearInFlight(urls: [item.url, finalURL])
            await appendHistoryRecord(record)
        }

        activeJob = nil
        isProcessingQueue = false
        onEvent(.activeJobChanged(nil))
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
