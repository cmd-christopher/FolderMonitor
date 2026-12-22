import Foundation

public struct GlobalSettings: Codable, Hashable, Sendable {
    public var ollamaBaseURL: String
    public var defaultOllamaModel: String
    public var ollamaTimeoutSeconds: Int
    public var stabilityWaitSeconds: Double
    public var stabilityMaxWaitSeconds: Double
    public var notificationsEnabled: Bool
    public var launchAtLogin: Bool
    public var showDockIcon: Bool
    public var isPaused: Bool
    public var customToolPaths: [String]

    public static let defaultToolPaths: [String] = [
        "/opt/homebrew/bin",
        "/opt/homebrew/sbin",
        "/usr/local/bin",
        "/usr/bin",
        "/bin",
        "/usr/sbin",
        "/sbin"
    ]

    public init(
        ollamaBaseURL: String = "http://127.0.0.1:11434",
        defaultOllamaModel: String = "llama3.2",
        ollamaTimeoutSeconds: Int = 120,
        stabilityWaitSeconds: Double = 2.5,
        stabilityMaxWaitSeconds: Double = 90.0,
        notificationsEnabled: Bool = true,
        launchAtLogin: Bool = false,
        showDockIcon: Bool = false,
        isPaused: Bool = false,
        customToolPaths: [String] = GlobalSettings.defaultToolPaths
    ) {
        self.ollamaBaseURL = ollamaBaseURL
        self.defaultOllamaModel = defaultOllamaModel
        self.ollamaTimeoutSeconds = ollamaTimeoutSeconds
        self.stabilityWaitSeconds = stabilityWaitSeconds
        self.stabilityMaxWaitSeconds = stabilityMaxWaitSeconds
        self.notificationsEnabled = notificationsEnabled
        self.launchAtLogin = launchAtLogin
        self.showDockIcon = showDockIcon
        self.isPaused = isPaused
        self.customToolPaths = customToolPaths
    }
}

public struct AppConfig: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var globalSettings: GlobalSettings
    public var rules: [WatchedFolderRule]

    public init(
        schemaVersion: Int = AppConfig.currentSchemaVersion,
        globalSettings: GlobalSettings = GlobalSettings(),
        rules: [WatchedFolderRule] = []
    ) {
        self.schemaVersion = schemaVersion
        self.globalSettings = globalSettings
        self.rules = rules
    }
}

extension GlobalSettings {
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        ollamaBaseURL = try c.value(.ollamaBaseURL, default: ollamaBaseURL)
        defaultOllamaModel = try c.value(.defaultOllamaModel, default: defaultOllamaModel)
        ollamaTimeoutSeconds = try c.value(.ollamaTimeoutSeconds, default: ollamaTimeoutSeconds)
        stabilityWaitSeconds = try c.value(.stabilityWaitSeconds, default: stabilityWaitSeconds)
        stabilityMaxWaitSeconds = try c.value(.stabilityMaxWaitSeconds, default: stabilityMaxWaitSeconds)
        notificationsEnabled = try c.value(.notificationsEnabled, default: notificationsEnabled)
        launchAtLogin = try c.value(.launchAtLogin, default: launchAtLogin)
        showDockIcon = try c.value(.showDockIcon, default: showDockIcon)
        isPaused = try c.value(.isPaused, default: isPaused)
        customToolPaths = try c.value(.customToolPaths, default: customToolPaths)
    }
}

extension AppConfig {
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rules = try c.decode([WatchedFolderRule].self, forKey: .rules)
        self.init(rules: rules)
        schemaVersion = try c.value(.schemaVersion, default: schemaVersion)
        globalSettings = try c.value(.globalSettings, default: globalSettings)
    }
}
