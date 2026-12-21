import Foundation
import UserNotifications

public protocol NotificationServiceProtocol: Sendable {
    func requestAuthorizationIfBundled() async
    func notify(title: String, subtitle: String?, body: String, sound: Bool) async
}

public struct NotificationService: NotificationServiceProtocol, Sendable {
    public init() {}

    private var isProperAppBundle: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
    }

    public func requestAuthorizationIfBundled() async {
        guard isProperAppBundle else { return }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    public func notify(title: String, subtitle: String?, body: String, sound: Bool) async {
        if isProperAppBundle {
            let content = UNMutableNotificationContent()
            content.title = title
            if let subtitle, !subtitle.isEmpty {
                content.subtitle = subtitle
            }
            content.body = body
            if sound {
                content.sound = .default
            }

            let request = UNNotificationRequest(
                identifier: "FolderMonitor-\(UUID().uuidString)",
                content: content,
                trigger: nil
            )
            do {
                try await UNUserNotificationCenter.current().add(request)
                return
            } catch {
                // Fall back to osascript if notification permissions were declined or unavailable
            }
        }

        await sendViaOSAScript(title: title, subtitle: subtitle, body: body, sound: sound)
    }

    private func sendViaOSAScript(title: String, subtitle: String?, body: String, sound: Bool) async {
        func escape(_ text: String) -> String {
            text
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\r", with: " ")
        }

        var script = "display notification \"\(escape(body))\" with title \"\(escape(title))\""
        if let subtitle, !subtitle.isEmpty {
            script += " subtitle \"\(escape(subtitle))\""
        }
        if sound {
            script += " sound name \"Glass\""
        }

        _ = try? await ProcessRunner.run(
            executablePath: "/usr/bin/osascript",
            arguments: ["-e", script],
            timeoutSeconds: 10
        )
    }
}

public struct NoOpNotificationService: NotificationServiceProtocol, Sendable {
    public init() {}
    public func requestAuthorizationIfBundled() async {}
    public func notify(title: String, subtitle: String?, body: String, sound: Bool) async {}
}
