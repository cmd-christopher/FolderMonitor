import SwiftUI
import FolderMonitorCore

struct MainSettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        ZStack(alignment: .bottom) {
            NavigationSplitView {
                sidebar
                    .navigationSplitViewColumnWidth(min: 225, ideal: 250, max: 300)
            } detail: {
                detailView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if let banner = model.bannerMessage {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(banner)
                        .font(.subheadline)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.primary.opacity(0.12), lineWidth: 1))
                .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                .padding(.bottom, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.bannerMessage)
        .alert("FolderMonitor", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var sidebar: some View {
        List(selection: $model.selection) {
            Section {
                ForEach(model.config.rules) { rule in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(ruleIndicatorColor(rule))
                            .frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.name.isEmpty ? "Untitled Rule" : rule.name)
                                .font(.body.weight(.medium))
                                .lineLimit(1)
                            Text(rule.abbreviatedFolderPath)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .padding(.vertical, 2)
                    .tag(SidebarDestination.rule(rule.id))
                    .contextMenu {
                        Button("Reveal Folder in Finder") {
                            model.revealInFinder(path: rule.expandedFolderPath)
                        }
                        Divider()
                        Button("Delete Rule", role: .destructive) {
                            model.deleteRule(id: rule.id)
                        }
                    }
                }

                Button {
                    if let path = model.pickFolder(title: "Choose Folder to Monitor") {
                        model.addRule(folderPath: path)
                    }
                } label: {
                    Label("Add Watched Folder…", systemImage: "plus.circle")
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .padding(.vertical, 4)

                if model.synologyScannerExists && !model.hasSynologyScannerRule {
                    Button {
                        model.addSynologyScannerRule()
                    } label: {
                        Label("Quick Add: Synology Scanner", systemImage: "scanner")
                            .foregroundStyle(.blue)
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 4)
                }
            } header: {
                Text("Watched Folders")
            }

            Section("Monitor") {
                HStack {
                    Label("Activity Log", systemImage: "clock.arrow.circlepath")
                    Spacer()
                    if !model.history.isEmpty {
                        Text("\(model.history.count)")
                            .font(.caption2.monospacedDigit())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.secondary.opacity(0.16), in: Capsule())
                    }
                }
                .tag(SidebarDestination.activity)

                HStack {
                    Label("General & AI", systemImage: "gearshape")
                    Spacer()
                    Circle()
                        .fill(model.ollamaConnected ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                }
                .tag(SidebarDestination.general)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                Divider()
                HStack(spacing: 8) {
                    Circle()
                        .fill(globalDotColor)
                        .frame(width: 8, height: 8)
                    Text(model.statusSummaryLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        model.togglePause()
                    } label: {
                        Image(systemName: model.config.globalSettings.isPaused ? "play.fill" : "pause.fill")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .help(model.config.globalSettings.isPaused ? "Resume monitoring" : "Pause all monitoring")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
            }
        }
    }

    @ViewBuilder
    private var detailView: some View {
        switch model.selection {
        case .rule(let id):
            if let binding = model.bindingForRule(id: id) {
                RuleDetailView(model: model, rule: binding)
            } else {
                emptyRuleWelcome
            }
        case .activity:
            ActivityLogView(model: model)
        case .general:
            GeneralSettingsView(model: model)
        case nil:
            emptyRuleWelcome
        }
    }

    private var emptyRuleWelcome: some View {
        VStack(spacing: 16) {
            Image(systemName: "folder.badge.gearshape")
                .font(.system(size: 46))
                .foregroundStyle(Color.accentColor)
            Text("Automate Incoming Scans & Files")
                .font(.title2.weight(.semibold))
            Text("Monitor any folder and automatically run OCR, rename files from their content with local Ollama, move or copy them, or trigger shell scripts.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)

            HStack(spacing: 12) {
                if model.synologyScannerExists && !model.hasSynologyScannerRule {
                    Button {
                        model.addSynologyScannerRule()
                    } label: {
                        Label("Set Up ~/SynologyDrive/Scanner", systemImage: "scanner")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }

                Button {
                    if let path = model.pickFolder(title: "Choose Folder to Monitor") {
                        model.addRule(folderPath: path)
                    }
                } label: {
                    Label("Choose Folder…", systemImage: "folder.badge.plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
        }
        .padding(32)
    }

    private var globalDotColor: Color {
        if model.activeJob != nil { return .blue }
        if model.config.globalSettings.isPaused { return .orange }
        if model.activeWatcherCount > 0 { return .green }
        return .secondary
    }

    private func ruleIndicatorColor(_ rule: WatchedFolderRule) -> Color {
        if model.config.globalSettings.isPaused || !rule.isEnabled { return .secondary }
        if !rule.folderExists { return .red }
        return (model.watcherStatuses[rule.id] ?? false) ? .green : .orange
    }
}
