import Foundation
import Testing
@testable import FolderMonitorCore

/// Ollama stand-in that can be switched between unavailable and working.
private actor FlakyOllama: OllamaClientProtocol {
    private(set) var isUp: Bool
    private(set) var calls = 0

    init(isUp: Bool) { self.isUp = isUp }
    func setUp(_ value: Bool) { isUp = value }

    func listModels(baseURL: String) async throws -> [OllamaModelInfo] { [] }

    func suggestFilename(
        baseURL: String, model: String, extractedText: String, originalFilename: String,
        pageOneImageBase64: String?, customInstructions: String, timeoutSeconds: TimeInterval
    ) async throws -> RenameSuggestion {
        calls += 1
        guard isUp else { throw URLError(.cannotConnectToHost) }
        return RenameSuggestion(date: "2026-12-17", title: "Water Bill")
    }
}

private final class Sandbox {
    let base: URL
    let watch: URL
    let paths: AppStoragePaths
    let ollama: FlakyOllama

    init(ollamaUp: Bool = true) throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("fm-rel-\(UUID().uuidString)", isDirectory: true)
        watch = base.appendingPathComponent("Watch", isDirectory: true)
        paths = AppStoragePaths(baseDirectory: base.appendingPathComponent("Store", isDirectory: true))
        ollama = FlakyOllama(isUp: ollamaUp)
        try FileManager.default.createDirectory(at: watch, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    func rule(actions: [FolderAction] = [.defaultSmartRename()]) -> WatchedFolderRule {
        WatchedFolderRule(name: "Scanner", folderPath: watch.path, fileFilter: FileFilter(allowedExtensions: ["txt"]), actions: actions)
    }

    func config(_ rule: WatchedFolderRule, paused: Bool = false) -> AppConfig {
        AppConfig(
            globalSettings: GlobalSettings(stabilityWaitSeconds: 0.1, stabilityMaxWaitSeconds: 5, isPaused: paused),
            rules: [rule]
        )
    }

    func coordinator() -> MonitorCoordinator {
        let engine = PipelineEngine(
            smartRenameService: SmartRenameService(ollamaClient: ollama),
            notificationService: NoOpNotificationService()
        )
        return MonitorCoordinator(paths: paths, pipelineEngine: engine)
    }

    @discardableResult
    func drop(_ name: String, _ text: String = "Water bill dated December 17, 2026") throws -> URL {
        let url = watch.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: watch.appendingPathComponent(name).path)
    }
}

private func waitFor(_ condition: () async -> Bool) async throws -> Bool {
    for _ in 0..<80 {
        if await condition() { return true }
        try await Task.sleep(nanoseconds: 100_000_000)
    }
    return false
}

@Suite("Reliability Tests")
struct ReliabilityTests {
    // MARK: Settings

    @Test("Settings missing newer keys load with defaults and keep their rules")
    func missingKeysUseDefaults() throws {
        let rule = WatchedFolderRule.synologyScannerPreset(folderPath: "/tmp/Scanner")
        let original = AppConfig(globalSettings: GlobalSettings(defaultOllamaModel: "mine"), rules: [rule])
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as! [String: Any]
        var settings = json["globalSettings"] as! [String: Any]
        settings.removeValue(forKey: "showDockIcon")
        json["globalSettings"] = settings
        var rules = json["rules"] as! [[String: Any]]
        rules[0].removeValue(forKey: "includeSubfolders")
        json["rules"] = rules

        let loaded = try JSONDecoder().decode(AppConfig.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(loaded == original)
    }

    @Test("An unreadable settings file is backed up before anything can replace it")
    func unreadableSettingsAreBackedUp() async throws {
        let box = try Sandbox()
        try box.paths.ensureDirectoryExists()
        let broken = Data("{ \"rules\": [ oops".utf8)
        try broken.write(to: box.paths.configFileURL)

        for _ in 0..<2 {
            let coordinator = box.coordinator()
            _ = await coordinator.bootstrap()
            #expect(await coordinator.configLoadIssue != nil)
        }
        #expect(try Data(contentsOf: box.paths.configFileURL) == broken)

        let coordinator = box.coordinator()
        _ = await coordinator.bootstrap()
        try await coordinator.updateConfig(AppConfig())
        let backups = try FileManager.default.contentsOfDirectory(at: box.paths.baseDirectory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("config.unreadable-") }
        #expect(backups.count == 1)
        #expect(try Data(contentsOf: #require(backups.first)) == broken)
    }

    // MARK: Catching up

    @Test("Scans that arrive while the app is closed are processed at next launch; older files are not")
    func catchesUpAfterRestart() async throws {
        let box = try Sandbox()
        try box.drop("OLD.txt")
        let first = box.coordinator()
        _ = await first.bootstrap()
        try await first.updateConfig(box.config(box.rule()))
        await first.stopAllWatchers()

        try box.drop("WHILE_OFF.txt")

        let second = box.coordinator()
        _ = await second.bootstrap()
        #expect(try await waitFor { box.exists("2026-12-17 - Water Bill.txt") })
        #expect(!box.exists("WHILE_OFF.txt"))
        #expect(box.exists("OLD.txt"))
        await second.stopAllWatchers()
    }

    @Test("Scans that arrive while paused are processed on resume; files from before the rule are not")
    func catchesUpAfterPause() async throws {
        let box = try Sandbox()
        try box.drop("OLD.txt")
        let rule = box.rule()
        let coordinator = box.coordinator()
        _ = await coordinator.bootstrap()
        try await coordinator.updateConfig(box.config(rule, paused: true))

        try box.drop("WHILE_PAUSED.txt")
        try await Task.sleep(nanoseconds: 600_000_000)
        #expect(box.exists("WHILE_PAUSED.txt"))

        try await coordinator.updateConfig(box.config(rule))
        #expect(try await waitFor { box.exists("2026-12-17 - Water Bill.txt") })
        #expect(box.exists("OLD.txt"))
        await coordinator.stopAllWatchers()
    }

    @Test("Widening a filter or re-enabling a rule leaves files already present alone")
    func ruleChangesDoNotTouchExistingFiles() async throws {
        let box = try Sandbox()
        let store = ProcessedStateStore(paths: box.paths)
        var rule = box.rule()
        await store.captureBaseline(for: rule)

        let csv = try box.drop("data.csv")
        let pending = try box.drop("pending.txt")
        rule.fileFilter.allowedExtensions = ["txt", "csv"]
        await store.captureBaseline(for: rule)
        #expect(await !store.shouldAutoProcess(url: csv, ruleID: rule.id))
        #expect(await store.shouldAutoProcess(url: pending, ruleID: rule.id))

        await store.resetBaseline(for: rule.id)
        await store.captureBaseline(for: rule)
        #expect(await !store.shouldAutoProcess(url: pending, ruleID: rule.id))
    }

    // MARK: Reused names

    @Test("A new scan reusing an already-renamed file's name is processed")
    func reusedNameIsNew() async throws {
        let box = try Sandbox()
        let store = ProcessedStateStore(paths: box.paths)
        let rule = box.rule()
        await store.captureBaseline(for: rule)

        let scan = try box.drop("SCAN_0001.txt", "first")
        let renamed = box.watch.appendingPathComponent("renamed.txt")
        try FileManager.default.moveItem(at: scan, to: renamed)
        await store.markProcessed(finalURL: renamed, originalURL: scan, ruleID: rule.id)
        try box.drop("SCAN_0001.txt", "second")

        #expect(await store.shouldAutoProcess(url: scan, ruleID: rule.id))
        #expect(await !store.shouldAutoProcess(url: renamed, ruleID: rule.id))

        // ...and the same holds after a restart
        let reloaded = ProcessedStateStore(paths: box.paths)
        await reloaded.captureBaseline(for: rule)
        #expect(await reloaded.shouldAutoProcess(url: scan, ruleID: rule.id))
        #expect(await !reloaded.shouldAutoProcess(url: renamed, ruleID: rule.id))
    }

    // MARK: Retries

    @Test("A failed file is retried automatically, across a restart, in the same log entry")
    func automaticRetry() async throws {
        let box = try Sandbox(ollamaUp: false)
        let first = box.coordinator()
        _ = await first.bootstrap()
        try await first.updateConfig(box.config(box.rule()))
        try box.drop("SCAN.txt")
        #expect(try await waitFor { await first.currentHistory().first?.nextRetryAt != nil })
        let failed = try #require(await first.currentHistory().first)
        #expect(failed.status == .failed)
        await first.stopAllWatchers()

        await box.ollama.setUp(true)
        let second = box.coordinator()
        _ = await second.bootstrap()
        await second.processDueRetries()
        #expect(box.exists("SCAN.txt"), "Not due yet")

        await second.processDueRetries(now: Date().addingTimeInterval(120))
        #expect(try await waitFor { await second.currentHistory().first?.status == .completed })
        let history = await second.currentHistory()
        #expect(history.count == 1)
        #expect(history.first?.id == failed.id)
        #expect(history.first?.nextRetryAt == nil)
        #expect(box.exists("2026-12-17 - Water Bill.txt"))

        _ = try await second.undoRecord(id: failed.id)
        #expect(box.exists("SCAN.txt"))
        await second.stopAllWatchers()
    }

    @Test("Automatic retries stop after the last delay, and manual Retry still works")
    func retriesGiveUpThenManual() async throws {
        let box = try Sandbox(ollamaUp: false)
        let coordinator = box.coordinator()
        _ = await coordinator.bootstrap()
        try await coordinator.updateConfig(box.config(box.rule()))
        try box.drop("SCAN.txt")
        #expect(try await waitFor { await coordinator.currentHistory().first?.nextRetryAt != nil })

        for attempt in 1...MonitorCoordinator.defaultRetryDelays.count {
            await coordinator.processDueRetries(now: .distantFuture.addingTimeInterval(-1))
            #expect(try await waitFor { await coordinator.currentHistory().first?.retryCount == attempt })
            #expect(try await waitFor { await coordinator.currentActiveJob() == nil })
        }
        let exhausted = try #require(await coordinator.currentHistory().first)
        #expect(exhausted.nextRetryAt == nil)
        #expect(exhausted.canRetry)

        await box.ollama.setUp(true)
        try await coordinator.retryRecord(id: exhausted.id)
        #expect(try await waitFor { box.exists("2026-12-17 - Water Bill.txt") })
        await coordinator.stopAllWatchers()
    }

    @Test("Rules whose script already ran are not retried unattended")
    func scriptsAreNotRepeated() async throws {
        let box = try Sandbox(ollamaUp: false)
        let script = FolderAction(kind: .runShellScript(ShellScriptActionConfig(script: "true")))
        let coordinator = box.coordinator()
        _ = await coordinator.bootstrap()
        try await coordinator.updateConfig(box.config(box.rule(actions: [script, .defaultSmartRename()])))
        try box.drop("SCAN.txt")
        #expect(try await waitFor { await coordinator.currentHistory().first?.status == .failed })
        let record = try #require(await coordinator.currentHistory().first)
        #expect(record.nextRetryAt == nil)
        #expect(record.canRetry)
        await coordinator.stopAllWatchers()
    }

    @Test("Clearing the log keeps files that are still waiting for a retry")
    func clearKeepsPendingRetries() async throws {
        let box = try Sandbox(ollamaUp: false)
        let coordinator = box.coordinator()
        _ = await coordinator.bootstrap()
        try await coordinator.updateConfig(box.config(box.rule()))
        try box.drop("SCAN.txt")
        #expect(try await waitFor { await coordinator.currentHistory().first?.nextRetryAt != nil })
        await coordinator.clearHistory()
        #expect(await coordinator.currentHistory().count == 1)
        await coordinator.stopAllWatchers()
    }
}
