import SwiftUI
import FolderMonitorCore

struct RuleTestSheet: View {
    @Bindable var model: AppModel
    let rule: WatchedFolderRule
    @Environment(\.dismiss) private var dismiss

    @State private var selectedFileURL: URL?
    @State private var dryRun: Bool = true
    @State private var isRunning: Bool = false
    @State private var result: ActivityRecord?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Test Rule: \(rule.name)")
                        .font(.title3.weight(.semibold))
                    Text("Preview OCR detection and Ollama's suggested filename before modifying files.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            Divider()

            HStack(spacing: 10) {
                Text(selectedFileURL?.path ?? "No file selected")
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(selectedFileURL == nil ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.12), lineWidth: 1))

                Button("Choose File…") {
                    if let url = model.pickFile(title: "Choose Sample File", initialDirectory: rule.folderPath) {
                        selectedFileURL = url
                        result = nil
                    }
                }
            }

            HStack {
                Toggle("Dry Run Preview (no files modified)", isOn: $dryRun)
                Spacer()
                Button {
                    guard let fileURL = selectedFileURL else { return }
                    isRunning = true
                    result = nil
                    Task {
                        let rec = await model.testRule(rule, on: fileURL, dryRun: dryRun)
                        self.result = rec
                        self.isRunning = false
                    }
                } label: {
                    if isRunning {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Running…")
                        }
                    } else {
                        Label(dryRun ? "Preview Actions" : "Run Actions Now", systemImage: "play.fill")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(selectedFileURL == nil || isRunning)
            }

            if let result {
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: result.status == .failed ? "xmark.circle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(result.status == .failed ? .red : .green)
                            Text(result.isDryRun ? "Preview Complete" : result.status.displayName)
                                .font(.headline)
                            Spacer()
                            if result.currentFilename != result.originalFilename {
                                Text("→ \(result.currentFilename)")
                                    .font(.callout.weight(.semibold))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }

                        ForEach(result.stepResults) { step in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(step.actionTitle)
                                        .font(.subheadline.weight(.medium))
                                    Spacer()
                                    Text(step.status.rawValue.capitalized)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(step.status == .failed ? .red : (step.status == .skipped ? .secondary : .green))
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
                            .padding(10)
                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            } else {
                Spacer()
            }
        }
        .padding(20)
        .frame(width: 600, height: 440)
    }
}
