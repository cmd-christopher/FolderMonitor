import SwiftUI
import AppKit
import FolderMonitorCore

struct MenuBarView: View {
    @Bindable var model: AppModel
    let onOpenSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack(spacing: 10) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 9, height: 9)
                VStack(alignment: .leading, spacing: 1) {
                    Text("FolderMonitor")
                        .font(.headline)
                    Text(model.statusSummaryLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    model.togglePause()
                } label: {
                    Label(
                        model.config.globalSettings.isPaused ? "Resume" : "Pause",
                        systemImage: model.config.globalSettings.isPaused ? "play.fill" : "pause.fill"
                    )
                    .labelStyle(.titleAndIcon)
                    .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            if let job = model.activeJob {
                Divider()
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(job.filename)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text("Running rule: \(job.ruleName)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.accentColor.opacity(0.08))
            }

            Divider()

            // Watched Folders quick summary
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("WATCHED FOLDERS")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if model.synologyScannerExists && !model.hasSynologyScannerRule {
                        Button("+ Synology Scanner") {
                            model.addSynologyScannerRule()
                            onOpenSettings()
                        }
                        .buttonStyle(.link)
                        .font(.caption2)
                    }
                }

                if model.config.rules.isEmpty {
                    Text("No folders configured yet. Open Settings to add your Scanner folder.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                } else {
                    ForEach(model.config.rules.prefix(5)) { rule in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(ruleStatusColor(rule))
                                .frame(width: 7, height: 7)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(rule.name)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                Text(rule.abbreviatedFolderPath)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer()
                            Button {
                                model.selection = .rule(rule.id)
                                onOpenSettings()
                            } label: {
                                Image(systemName: "slider.horizontal.3")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                            .help("Configure rule")
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider()

            // Recent Activity
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("RECENT ACTIVITY")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !model.history.isEmpty {
                        Button("View All") {
                            model.selection = .activity
                            onOpenSettings()
                        }
                        .buttonStyle(.link)
                        .font(.caption2)
                    }
                }

                if model.history.isEmpty {
                    Text("Waiting for new files to arrive...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                } else {
                    ForEach(model.history.prefix(4)) { record in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: statusIcon(record.status))
                                .foregroundStyle(recordStatusColor(record.status))
                                .font(.caption)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(record.currentFilename)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text(record.summary)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            HStack(spacing: 4) {
                                if record.canUndoPathChange {
                                    Button {
                                        model.undoRecord(id: record.id)
                                    } label: {
                                        Image(systemName: "arrow.uturn.backward")
                                            .font(.caption2)
                                    }
                                    .buttonStyle(.borderless)
                                    .help("Undo rename/move")
                                }
                                Button {
                                    model.revealInFinder(path: record.currentPath)
                                } label: {
                                    Image(systemName: "folder")
                                        .font(.caption2)
                                }
                                .buttonStyle(.borderless)
                                .help("Reveal in Finder")
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider()

            // Footer actions
            HStack {
                Button {
                    onOpenSettings()
                } label: {
                    Label("Open Settings…", systemImage: "gearshape")
                }
                .buttonStyle(.borderless)

                Spacer()

                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
            }
            .font(.subheadline)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(width: 350)
    }

    private var statusColor: Color {
        if model.activeJob != nil { return .blue }
        if model.config.globalSettings.isPaused { return .orange }
        if model.activeWatcherCount > 0 { return .green }
        return .secondary
    }

    private func ruleStatusColor(_ rule: WatchedFolderRule) -> Color {
        if model.config.globalSettings.isPaused || !rule.isEnabled { return .secondary }
        if !rule.folderExists { return .red }
        return (model.watcherStatuses[rule.id] ?? false) ? .green : .orange
    }

    private func statusIcon(_ status: JobStatus) -> String {
        switch status {
        case .running: return "arrow.triangle.2.circlepath"
        case .completed: return "checkmark.circle.fill"
        case .completedWithWarnings: return "exclamationmark.triangle.fill"
        case .skipped: return "minus.circle"
        case .failed: return "xmark.circle.fill"
        }
    }

    private func recordStatusColor(_ status: JobStatus) -> Color {
        switch status {
        case .running: return .blue
        case .completed: return .green
        case .completedWithWarnings: return .orange
        case .skipped: return .secondary
        case .failed: return .red
        }
    }
}
