import SwiftUI
import FolderMonitorCore

struct ActivityLogView: View {
    @Bindable var model: AppModel
    @State private var searchText: String = ""
    @State private var statusFilter: StatusFilter = .all
    @State private var expandedRecordIDs: Set<UUID> = []

    enum StatusFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case completed = "Completed"
        case skipped = "Skipped"
        case failed = "Failed"

        var id: String { rawValue }
    }

    private var filteredHistory: [ActivityRecord] {
        model.history.filter { record in
            switch statusFilter {
            case .all: break
            case .completed:
                if record.status != .completed && record.status != .completedWithWarnings { return false }
            case .skipped:
                if record.status != .skipped { return false }
            case .failed:
                if record.status != .failed { return false }
            }

            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !q.isEmpty {
                let hay = "\(record.ruleName) \(record.originalFilename) \(record.currentFilename) \(record.summary)".lowercased()
                if !hay.contains(q) { return false }
            }
            return true
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Toolbar
            HStack(spacing: 12) {
                Text("Activity Log")
                    .font(.title2.weight(.semibold))

                Spacer()

                Picker("Filter", selection: $statusFilter) {
                    ForEach(StatusFilter.allCases) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 280)

                TextField("Search files or rules…", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)

                Button("Clear") {
                    model.clearHistory()
                }
                .disabled(model.history.isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            if filteredHistory.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 36))
                        .foregroundStyle(.secondary)
                    Text(model.history.isEmpty ? "No Activity Yet" : "No Matching Entries")
                        .font(.headline)
                    Text(model.history.isEmpty
                         ? "Processed files, rename history, OCR statistics, and any errors will appear here with one-click Undo."
                         : "Try clearing your search or status filter.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 380)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(filteredHistory) { record in
                            activityRow(record)
                        }
                    }
                    .padding(20)
                }
            }
        }
    }

    private func activityRow(_ record: ActivityRecord) -> some View {
        let isExpanded = expandedRecordIDs.contains(record.id)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: statusIcon(record.status))
                    .foregroundStyle(statusColor(record.status))
                    .font(.title3)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        if record.originalFilename != record.currentFilename && record.undoneAt == nil {
                            Text(record.originalFilename)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .strikethrough()
                                .lineLimit(1)
                            Image(systemName: "arrow.right")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(record.currentFilename)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                        } else {
                            Text(record.currentFilename)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                        }

                        if record.undoneAt != nil {
                            Text("Undone")
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Color.orange.opacity(0.15), in: Capsule())
                                .foregroundStyle(.orange)
                        }
                    }

                    Text(record.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 10) {
                        Label(record.ruleName, systemImage: "folder")
                        Text(record.startedAt.formatted(date: .abbreviated, time: .shortened))
                        if let finished = record.finishedAt {
                            let dur = finished.timeIntervalSince(record.startedAt)
                            Text(String(format: "%.1fs", max(0, dur)))
                        }
                        if let nextRetry = record.nextRetryAt {
                            Label(
                                nextRetry > Date()
                                    ? "Retries at \(nextRetry.formatted(date: .omitted, time: .shortened))"
                                    : "Retrying soon",
                                systemImage: "clock.arrow.circlepath"
                            )
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                }

                Spacer()

                HStack(spacing: 6) {
                    if record.canRetry {
                        Button {
                            model.retryRecord(id: record.id)
                        } label: {
                            Label("Retry", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    if record.canUndoPathChange {
                        Button {
                            model.undoRecord(id: record.id)
                        } label: {
                            Label("Undo", systemImage: "arrow.uturn.backward")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Button {
                        model.revealInFinder(path: record.currentPath)
                    } label: {
                        Image(systemName: "folder")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Reveal in Finder")

                    if !record.stepResults.isEmpty {
                        Button {
                            if isExpanded {
                                expandedRecordIDs.remove(record.id)
                            } else {
                                expandedRecordIDs.insert(record.id)
                            }
                        } label: {
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        }
                        .buttonStyle(.borderless)
                        .help("Show step details")
                    }
                }
            }

            if isExpanded && !record.stepResults.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(record.stepResults) { step in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: stepIcon(step.status))
                                .foregroundStyle(stepColor(step.status))
                                .font(.caption)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(step.actionTitle)
                                        .font(.caption.weight(.semibold))
                                    Spacer()
                                    Text(String(format: "%.2fs", step.durationSeconds))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                Text(step.summary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if let details = step.details, !details.isEmpty {
                                    Text(details)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                    }
                }
                .padding(.leading, 28)
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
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

    private func statusColor(_ status: JobStatus) -> Color {
        switch status {
        case .running: return .blue
        case .completed: return .green
        case .completedWithWarnings: return .orange
        case .skipped: return .secondary
        case .failed: return .red
        }
    }

    private func stepIcon(_ status: StepStatus) -> String {
        switch status {
        case .succeeded: return "checkmark.circle.fill"
        case .skipped: return "arrow.uturn.right.circle"
        case .failed: return "xmark.circle.fill"
        }
    }

    private func stepColor(_ status: StepStatus) -> Color {
        switch status {
        case .succeeded: return .green
        case .skipped: return .secondary
        case .failed: return .red
        }
    }
}
