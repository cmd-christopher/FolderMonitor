import Foundation
import ServiceManagement

public enum LaunchAtLoginError: Error, LocalizedError {
    case requiresAppBundle
    case updateFailed(String)

    public var errorDescription: String? {
        switch self {
        case .requiresAppBundle:
            return "Launch at Login requires running the bundled FolderMonitor.app from /Applications."
        case .updateFailed(let msg):
            return "Could not update Launch at Login: \(msg)"
        }
    }
}

public enum LaunchAtLoginManager {
    public static var isBundledApp: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    public static var isEnabled: Bool {
        guard isBundledApp else { return false }
        return SMAppService.mainApp.status == .enabled
    }

    public static func setEnabled(_ enabled: Bool) throws {
        guard isBundledApp else {
            throw LaunchAtLoginError.requiresAppBundle
        }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            throw LaunchAtLoginError.updateFailed(error.localizedDescription)
        }
    }
}
