import SwiftUI
import FolderMonitorCore

struct GeneralSettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("General & Local AI Settings")
                    .font(.title2.weight(.semibold))

                if model.synologyScannerExists && !model.hasSynologyScannerRule {
                    quickSetupBanner
                }

                ollamaCard
                prerequisitesCard
                syncAndBehaviorCard
                appLifecycleCard
            }
            .padding(22)
        }
    }

    private var quickSetupBanner: some View {
        HStack(spacing: 14) {
            Image(systemName: "scanner")
                .font(.title)
                .foregroundStyle(.blue)
            VStack(alignment: .leading, spacing: 3) {
                Text("Synology Drive Scanner Folder Detected")
                    .font(.headline)
                Text("Ready to monitor ~/SynologyDrive/Scanner — existing scans stay untouched; newly scanned PDFs are OCRed and renamed automatically with local Ollama.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Set Up Now") {
                model.addSynologyScannerRule()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(14)
        .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.blue.opacity(0.22), lineWidth: 1))
    }

    private var ollamaCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Local Ollama AI (Private On-Device Renaming)", systemImage: "cpu")
                    .font(.headline)
                Spacer()
                HStack(spacing: 6) {
                    Circle()
                        .fill(model.ollamaConnected ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)
                    Text(model.ollamaStatusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 8) {
                Text("Server URL")
                    .frame(width: 110, alignment: .leading)
                TextField("http://127.0.0.1:11434", text: Binding(
                    get: { model.config.globalSettings.ollamaBaseURL },
                    set: {
                        model.config.globalSettings.ollamaBaseURL = $0
                        model.saveConfig()
                    }
                ))
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))

                Button {
                    Task { await model.refreshOllamaModels() }
                } label: {
                    if model.isRefreshingModels {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(model.isRefreshingModels)
            }

            HStack(spacing: 8) {
                Text("Default Model")
                    .frame(width: 110, alignment: .leading)

                let chatModels = model.availableModels.filter { !$0.isEmbeddingModel }

                if chatModels.isEmpty {
                    TextField("e.g. llama3.2, qwen2.5, gemma3", text: Binding(
                        get: { model.config.globalSettings.defaultOllamaModel },
                        set: {
                            model.config.globalSettings.defaultOllamaModel = $0
                            model.saveConfig()
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                } else {
                    Picker("", selection: Binding(
                        get: { model.config.globalSettings.defaultOllamaModel },
                        set: {
                            model.config.globalSettings.defaultOllamaModel = $0
                            model.saveConfig()
                        }
                    )) {
                        ForEach(chatModels) { m in
                            Text(m.formattedSize.isEmpty ? m.name : "\(m.name) (\(m.formattedSize))")
                                .tag(m.name)
                        }
                        if !chatModels.contains(where: { $0.name == model.config.globalSettings.defaultOllamaModel }) {
                            Text("\(model.config.globalSettings.defaultOllamaModel) (not installed)")
                                .tag(model.config.globalSettings.defaultOllamaModel)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 360)
                }

                Spacer()
            }

            HStack(spacing: 8) {
                Text("Timeout")
                    .frame(width: 110, alignment: .leading)
                Stepper(
                    "\(model.config.globalSettings.ollamaTimeoutSeconds) seconds",
                    value: Binding(
                        get: { model.config.globalSettings.ollamaTimeoutSeconds },
                        set: {
                            model.config.globalSettings.ollamaTimeoutSeconds = $0
                            model.saveConfig()
                        }
                    ),
                    in: 15...300,
                    step: 15
                )
                Spacer()
            }

            Text("All document analysis runs locally against your Ollama server — scanned PDFs never leave your local network.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .font(.subheadline)
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    private var prerequisitesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("OCR Command-Line Tools", systemImage: "wrench.and.screwdriver")
                    .font(.headline)
                Spacer()
                Button("Re-check") {
                    model.refreshToolStatuses()
                }
                .controlSize(.small)
            }

            ForEach(model.toolStatuses) { tool in
                HStack(spacing: 10) {
                    Image(systemName: tool.isAvailable ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(tool.isAvailable ? .green : .orange)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(tool.name)
                            .font(.subheadline.weight(.medium))
                        Text(tool.purpose)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let path = tool.path {
                        Text(path)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    } else {
                        Text(tool.installHint)
                            .font(.caption.monospaced())
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    private var syncAndBehaviorCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Cloud Drive & Sync Safety", systemImage: "externaldrive.connected.to.line.below")
                .font(.headline)

            HStack {
                Text("File stability wait")
                    .frame(width: 150, alignment: .leading)
                Stepper(
                    String(format: "%.1f seconds", model.config.globalSettings.stabilityWaitSeconds),
                    value: Binding(
                        get: { model.config.globalSettings.stabilityWaitSeconds },
                        set: {
                            model.config.globalSettings.stabilityWaitSeconds = $0
                            model.saveConfig()
                        }
                    ),
                    in: 0.5...15.0,
                    step: 0.5
                )
                Spacer()
            }

            Text("FolderMonitor waits until a newly scanned PDF stops growing, passes a PDF header/EOF check, and finishes downloading before running OCR or renaming.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .font(.subheadline)
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    private var appLifecycleCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Application", systemImage: "macwindow")
                .font(.headline)

            Toggle("Launch FolderMonitor automatically at login", isOn: Binding(
                get: { model.config.globalSettings.launchAtLogin },
                set: { model.setLaunchAtLogin($0) }
            ))

            Toggle("Show icon in Dock (otherwise menu bar only)", isOn: Binding(
                get: { model.config.globalSettings.showDockIcon },
                set: { model.setShowDockIcon($0) }
            ))

            Toggle("Enable macOS notifications", isOn: Binding(
                get: { model.config.globalSettings.notificationsEnabled },
                set: {
                    model.config.globalSettings.notificationsEnabled = $0
                    model.saveConfig()
                }
            ))
        }
        .font(.subheadline)
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }
}
