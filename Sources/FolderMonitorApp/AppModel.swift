import Foundation
import SwiftUI
import AppKit
import FolderMonitorCore

public enum SidebarDestination: Hashable {
    case rule(UUID)
    case activity
    case general
}

@MainActor
@Observable
public final class AppModel {
    public var config: AppConfig = AppConfig()
    public var history: [ActivityRecord] = []
    public var activeJob: ActiveJobInfo?
    public var watcherStatuses: [UUID: Bool] = [:]

    public var availableModels: [OllamaModelInfo] = []
    public var ollamaConnected: Bool = false
    public var ollamaStatusMessage: String = "Checking Ollama..."
    public var isRefreshingModels: Bool = false

    public var toolStatuses: [ToolStatus] = []
    public var selection: SidebarDestination? = .general

    public var bannerMessage: String?
    public var errorMessage: String?

    private var coordinator: MonitorCoordinator!
    private var didBootstrap = false
    /// False if the settings file couldn't be read, so nothing is saved without the user asking.
    private var settingsAreReadable = true

    public static let defaultSynologyScannerPath: String = {
        ("~/SynologyDrive/Scanner" as NSString).expandingTildeInPath
    }()

    public var synologyScannerExists: Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: Self.defaultSynologyScannerPath, isDirectory: &isDir) && isDir.boolValue
    }

    public var hasSynologyScannerRule: Bool {
        let canonicalScanner = URL(fileURLWithPath: Self.defaultSynologyScannerPath)
            .resolvingSymlinksInPath().standardizedFileURL.path
        return config.rules.contains { rule in
            URL(fileURLWithPath: rule.expandedFolderPath)
                .resolvingSymlinksInPath().standardizedFileURL.path == canonicalScanner
        }
    }

    public var activeWatcherCount: Int {
        watcherStatuses.values.filter { $0 }.count
    }

    public var menuBarSymbolName: String {
        if activeJob != nil {
            return "arrow.triangle.2.circlepath"
        }
        if config.globalSettings.isPaused {
            return "pause.circle"
        }
        if activeWatcherCount > 0 {
            return "folder.badge.gearshape"
        }
        return "folder"
    }

    public var statusSummaryLine: String {
        if let job = activeJob {
            return "Processing \(job.filename)..."
        }
        if config.globalSettings.isPaused {
            return "Monitoring paused"
        }
        let count = activeWatcherCount
        if count == 0 {
            return config.rules.isEmpty ? "No folders configured" : "No active watchers"
        }
        return count == 1 ? "Watching 1 folder" : "Watching \(count) folders"
    }

    public init() {
        self.coordinator = MonitorCoordinator { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleCoordinatorEvent(event)
            }
        }
    }

    public func bootstrap() async {
        guard !didBootstrap else { return }
        didBootstrap = true

        let (loadedConfig, loadedHistory) = await coordinator.bootstrap()
        self.config = loadedConfig
        self.history = loadedHistory
        let configLoadIssue = await coordinator.configLoadIssue
        self.settingsAreReadable = configLoadIssue == nil
        if let configLoadIssue {
            errorMessage = configLoadIssue
        }
        self.watcherStatuses = await coordinator.currentWatcherStatuses()
        self.activeJob = await coordinator.currentActiveJob()

        if let firstRule = config.rules.first {
            selection = .rule(firstRule.id)
        } else {
            selection = .general
        }

        applyDockIconPolicy(config.globalSettings.showDockIcon)
        refreshToolStatuses()
        await refreshOllamaModels()
    }

    public func shutdown() async {
        await coordinator.stopAllWatchers()
    }

    private func handleCoordinatorEvent(_ event: CoordinatorEvent) {
        switch event {
        case .activeJobChanged(let info):
            self.activeJob = info
        case .recordAdded(let record):
            self.history.insert(record, at: 0)
            if self.history.count > 500 {
                self.history = Array(self.history.prefix(500))
            }
        case .recordUpdated(let record):
            if let idx = self.history.firstIndex(where: { $0.id == record.id }) {
                self.history[idx] = record
            }
        case .watcherStatusChanged(let map):
            self.watcherStatuses = map
        }
    }

    // MARK: - Config Persistence

    public func saveConfig() {
        let snapshot = config
        Task {
            do {
                try await coordinator.updateConfig(snapshot)
            } catch {
                self.errorMessage = "Failed to save settings: \(error.localizedDescription)"
            }
        }
    }

    public func togglePause() {
        config.globalSettings.isPaused.toggle()
        saveConfig()
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLoginManager.setEnabled(enabled)
            config.globalSettings.launchAtLogin = enabled
            saveConfig()
        } catch {
            errorMessage = error.localizedDescription
            config.globalSettings.launchAtLogin = LaunchAtLoginManager.isEnabled
        }
    }

    public func setShowDockIcon(_ show: Bool) {
        config.globalSettings.showDockIcon = show
        applyDockIconPolicy(show)
        saveConfig()
    }

    private func applyDockIconPolicy(_ show: Bool) {
        NSApp.setActivationPolicy(show ? .regular : .accessory)
    }

    // MARK: - Rules

    public func addRule(folderPath: String, name: String? = nil) {
        let folderName = URL(fileURLWithPath: folderPath).lastPathComponent
        let rule = WatchedFolderRule(
            name: (name?.isEmpty == false ? name! : (folderName.isEmpty ? "Watched Folder" : folderName)),
            folderPath: folderPath,
            isEnabled: true
        )
        config.rules.append(rule)
        selection = .rule(rule.id)
        saveConfig()
        showBanner("Added rule \"\(rule.name)\" (watching new arrivals).")
    }

    public func addSynologyScannerRule() {
        let rule = WatchedFolderRule.synologyScannerPreset(
            folderPath: Self.defaultSynologyScannerPath,
            enabled: true
        )
        config.rules.append(rule)
        selection = .rule(rule.id)
        saveConfig()
        showBanner("Synology Scanner rule added — existing scans untouched; new scans will auto-OCR & rename.")
    }

    public func deleteRule(id: UUID) {
        config.rules.removeAll { $0.id == id }
        if case .rule(let selectedID) = selection, selectedID == id {
            if let first = config.rules.first {
                selection = .rule(first.id)
            } else {
                selection = .general
            }
        }
        saveConfig()
    }

    public func bindingForRule(id: UUID) -> Binding<WatchedFolderRule>? {
        guard config.rules.contains(where: { $0.id == id }) else { return nil }
        return Binding(
            get: {
                self.config.rules.first(where: { $0.id == id }) ?? WatchedFolderRule(name: "", folderPath: "")
            },
            set: { updated in
                if let idx = self.config.rules.firstIndex(where: { $0.id == id }) {
                    self.config.rules[idx] = updated
                    self.saveConfig()
                }
            }
        )
    }

    public func countMatchingExistingFiles(for rule: WatchedFolderRule) -> Int {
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

        var count = 0
        while let url = enumerator.nextObject() as? URL {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            if rule.fileFilter.matches(fileURL: url) {
                count += 1
            }
        }
        return count
    }

    public func processExistingFiles(ruleID: UUID) {
        Task {
            let queued = await coordinator.processExistingFiles(ruleID: ruleID)
            if queued == 0 {
                showBanner("No matching existing files found to queue.")
            } else {
                showBanner("Queued \(queued) existing file\(queued == 1 ? "" : "s") for processing.")
            }
        }
    }

    public func testRule(_ rule: WatchedFolderRule, on fileURL: URL, dryRun: Bool) async -> ActivityRecord {
        await coordinator.testRuleOnFile(url: fileURL, rule: rule, dryRun: dryRun)
    }

    // MARK: - Activity & Undo

    public func undoRecord(id: UUID) {
        Task {
            do {
                let updated = try await coordinator.undoRecord(id: id)
                showBanner("Restored \(updated.currentFilename)")
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func retryRecord(id: UUID) {
        Task {
            do {
                try await coordinator.retryRecord(id: id)
                showBanner("Queued for another try.")
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func clearHistory() {
        Task {
            await coordinator.clearHistory()
            self.history = await coordinator.currentHistory()
        }
    }

    public func revealInFinder(path: String) {
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            let parent = url.deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: parent.path) {
                NSWorkspace.shared.open(parent)
            } else {
                errorMessage = "File or folder no longer exists at: \(path)"
            }
        }
    }

    // MARK: - Ollama & Tools

    public func refreshOllamaModels() async {
        isRefreshingModels = true
        defer { isRefreshingModels = false }

        let client = OllamaClient()
        let baseURL = config.globalSettings.ollamaBaseURL
        do {
            let models = try await client.listModels(baseURL: baseURL)
            self.availableModels = models
            self.ollamaConnected = true
            let chatCount = models.filter { !$0.isEmbeddingModel }.count
            self.ollamaStatusMessage = "Connected · \(chatCount) chat/vision model\(chatCount == 1 ? "" : "s")"

            // If selected default model isn't installed, auto-pick a sensible available model
            let nonEmbed = models.filter { !$0.isEmbeddingModel }
            if settingsAreReadable && !nonEmbed.isEmpty && !nonEmbed.contains(where: { $0.name == config.globalSettings.defaultOllamaModel }) {
                if let preferred = nonEmbed.first(where: { $0.name.lowercased().contains("gemma") })
                    ?? nonEmbed.first(where: { $0.name.lowercased().contains("qwen") })
                    ?? nonEmbed.first(where: { $0.name.lowercased().contains("llama") })
                    ?? nonEmbed.first {
                    config.globalSettings.defaultOllamaModel = preferred.name
                    saveConfig()
                }
            }
        } catch {
            self.ollamaConnected = false
            self.availableModels = []
            self.ollamaStatusMessage = "Not reachable: \(error.localizedDescription)"
        }
    }

    public func refreshToolStatuses() {
        let locator = ToolLocator(searchPaths: config.globalSettings.customToolPaths)
        self.toolStatuses = locator.checkPrerequisites()
    }

    // MARK: - Native Panels & Feedback

    public func pickFolder(title: String, initialPath: String? = nil) -> String? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        if let initialPath, !initialPath.isEmpty {
            let expanded = (initialPath as NSString).expandingTildeInPath
            if FileManager.default.fileExists(atPath: expanded) {
                panel.directoryURL = URL(fileURLWithPath: expanded, isDirectory: true)
            }
        }
        return panel.runModal() == .OK ? panel.url?.path : nil
    }

    public func pickFile(title: String, initialDirectory: String? = nil) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if let initialDirectory, !initialDirectory.isEmpty {
            let expanded = (initialDirectory as NSString).expandingTildeInPath
            if FileManager.default.fileExists(atPath: expanded) {
                panel.directoryURL = URL(fileURLWithPath: expanded, isDirectory: true)
            }
        }
        return panel.runModal() == .OK ? panel.url : nil
    }

    public func showBanner(_ message: String) {
        bannerMessage = message
        Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if self.bannerMessage == message {
                self.bannerMessage = nil
            }
        }
    }
}
