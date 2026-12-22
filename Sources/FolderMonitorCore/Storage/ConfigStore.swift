import Foundation

public struct AppStoragePaths: Sendable {
    public let baseDirectory: URL

    public init(baseDirectory: URL? = nil) {
        if let baseDirectory {
            self.baseDirectory = baseDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.baseDirectory = appSupport.appendingPathComponent("FolderMonitor", isDirectory: true)
        }
    }

    public var configFileURL: URL { baseDirectory.appendingPathComponent("config.json") }
    public var historyFileURL: URL { baseDirectory.appendingPathComponent("history.json") }
    public var stateFileURL: URL { baseDirectory.appendingPathComponent("processed_state.json") }

    public func ensureDirectoryExists() throws {
        try FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
    }
}

public enum ConfigStoreError: Error, LocalizedError, Sendable {
    case unreadable(backupPath: String?, reason: String)
    case saveBlocked(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let backupPath?, let reason):
            return "Your settings file could not be read, so no folders are being watched. A copy was kept at \(backupPath). (\(reason))"
        case .unreadable(nil, let reason):
            return "Your settings file could not be read or backed up, so no folders are being watched and changes will not be saved. (\(reason))"
        case .saveBlocked(let path):
            return "The existing settings file at \(path) could not be read or backed up, so it was not overwritten."
        }
    }
}

public actor ConfigStore {
    public let paths: AppStoragePaths
    /// True when an unreadable settings file exists that we could not copy aside; saving would destroy it.
    private var mustNotOverwrite = false
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(paths: AppStoragePaths = AppStoragePaths()) {
        self.paths = paths
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.encoder = enc
        self.decoder = JSONDecoder()
    }

    public func load() throws -> AppConfig {
        let url = paths.configFileURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            return AppConfig()
        }
        do {
            let data = try Data(contentsOf: url)
            let config = try decoder.decode(AppConfig.self, from: data)
            mustNotOverwrite = false
            return config
        } catch {
            let backup = backUpUnreadableFile(at: url)
            mustNotOverwrite = backup == nil
            throw ConfigStoreError.unreadable(backupPath: backup?.path, reason: error.localizedDescription)
        }
    }

    public func save(_ config: AppConfig) throws {
        guard !mustNotOverwrite else {
            throw ConfigStoreError.saveBlocked(paths.configFileURL.path)
        }
        try paths.ensureDirectoryExists()
        let data = try encoder.encode(config)
        try data.write(to: paths.configFileURL, options: [.atomic])
    }

    private func backUpUnreadableFile(at url: URL) -> URL? {
        let fm = FileManager.default
        // Reuse an identical earlier backup so repeated launches don't pile up copies
        let siblings = (try? fm.contentsOfDirectory(at: paths.baseDirectory, includingPropertiesForKeys: nil)) ?? []
        if let existing = siblings.first(where: {
            $0.lastPathComponent.hasPrefix("config.unreadable-") && fm.contentsEqual(atPath: $0.path, andPath: url.path)
        }) {
            return existing
        }
        let stamp = Int(Date().timeIntervalSince1970)
        let backup = paths.baseDirectory.appendingPathComponent("config.unreadable-\(stamp)-\(UUID().uuidString.prefix(4)).json")
        do {
            try fm.copyItem(at: url, to: backup)
            return backup
        } catch {
            return nil
        }
    }
}
