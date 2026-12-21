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

public actor ConfigStore {
    public let paths: AppStoragePaths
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
        let data = try Data(contentsOf: url)
        return try decoder.decode(AppConfig.self, from: data)
    }

    public func save(_ config: AppConfig) throws {
        try paths.ensureDirectoryExists()
        let data = try encoder.encode(config)
        try data.write(to: paths.configFileURL, options: [.atomic])
    }
}
