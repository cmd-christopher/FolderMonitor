import SwiftUI
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var onReopen: (() -> Void)?
    var onWillTerminate: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Default to accessory (menu-bar) unless user explicitly enables Dock icon in AppModel.bootstrap()
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            onReopen?()
        }
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        onWillTerminate?()
    }
}

@main
struct FolderMonitorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("FolderMonitor", id: "main") {
            MainSettingsView(model: model)
                .frame(minWidth: 880, minHeight: 580)
                .task {
                    appDelegate.onReopen = {
                        openWindow(id: "main")
                    }
                    appDelegate.onWillTerminate = {
                        Task { await model.shutdown() }
                    }
                    await model.bootstrap()
                }
        }
        .defaultSize(width: 980, height: 680)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }

        MenuBarExtra {
            MenuBarView(model: model) {
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
            .task {
                await model.bootstrap()
            }
        } label: {
            Image(systemName: model.menuBarSymbolName)
                .accessibilityLabel("FolderMonitor")
        }
        .menuBarExtraStyle(.window)
    }
}
