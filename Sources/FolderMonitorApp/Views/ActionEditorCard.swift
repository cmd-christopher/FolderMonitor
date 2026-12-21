import SwiftUI
import FolderMonitorCore

struct ActionEditorCard: View {
    @Bindable var model: AppModel
    @Binding var action: FolderAction
    let stepNumber: Int
    let canMoveUp: Bool
    let canMoveDown: Bool
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onDelete: () -> Void

    @State private var isExpanded: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Card Header
            HStack(spacing: 10) {
                Text("\(stepNumber)")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .background(Color.secondary.opacity(0.14), in: Circle())

                Image(systemName: action.kind.systemImage)
                    .foregroundStyle(action.isEnabled ? Color.accentColor : Color.secondary)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 1) {
                    Text(action.kind.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(action.isEnabled ? .primary : .secondary)
                    Text(action.kind.subtitleSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                HStack(spacing: 4) {
                    Button(action: onMoveUp) {
                        Image(systemName: "chevron.up")
                    }
                    .buttonStyle(.borderless)
                    .disabled(!canMoveUp)
                    .help("Move action up")

                    Button(action: onMoveDown) {
                        Image(systemName: "chevron.down")
                    }
                    .buttonStyle(.borderless)
                    .disabled(!canMoveDown)
                    .help("Move action down")
                }

                Toggle("", isOn: $action.isEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()

                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        isExpanded.toggle()
                    }
                } label: {
                    Image(systemName: isExpanded ? "chevron.down.circle" : "chevron.right.circle")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)

                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Remove action")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)

            if isExpanded {
                Divider()
                editorBody
                    .padding(14)
                    .opacity(action.isEnabled ? 1.0 : 0.55)
            }
        }
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    @ViewBuilder
    private var editorBody: some View {
        switch action.kind {
        case .ocrPDF(let cfg):
            ocrEditor(config: Binding(
                get: { cfg },
                set: { action.kind = .ocrPDF($0) }
            ))
        case .smartRename(let cfg):
            smartRenameEditor(config: Binding(
                get: { cfg },
                set: { action.kind = .smartRename($0) }
            ))
        case .moveOrCopy(let cfg):
            moveCopyEditor(config: Binding(
                get: { cfg },
                set: { action.kind = .moveOrCopy($0) }
            ))
        case .runShellScript(let cfg):
            shellScriptEditor(config: Binding(
                get: { cfg },
                set: { action.kind = .runShellScript($0) }
            ))
        case .notify(let cfg):
            notifyEditor(config: Binding(
                get: { cfg },
                set: { action.kind = .notify($0) }
            ))
        }
    }

    private func ocrEditor(config: Binding<OCRActionConfig>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 20) {
                Toggle("Skip if PDF already has searchable text", isOn: config.skipIfHasText)
                    .disabled(config.wrappedValue.forceOCR)
                Toggle("Force re-OCR", isOn: config.forceOCR)
            }

            HStack(spacing: 20) {
                Toggle("Deskew crooked pages", isOn: config.deskew)
                Toggle("Auto-rotate pages", isOn: config.rotatePages)
                Toggle("Keep .bak backup", isOn: config.keepBackup)
            }

            HStack(spacing: 16) {
                Picker("Output Type", selection: config.outputType) {
                    ForEach(PDFOutputType.allCases) { type in
                        Text(type.displayName).tag(type)
                    }
                }
                .frame(maxWidth: 260)

                Stepper(
                    "Min chars/page: \(config.wrappedValue.minCharsPerPage)",
                    value: config.minCharsPerPage,
                    in: 1...100
                )
            }
        }
        .font(.subheadline)
    }

    private func smartRenameEditor(config: Binding<SmartRenameActionConfig>) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
                Picker("Naming Format", selection: config.namingFormat) {
                    ForEach(NamingFormat.allCases) { fmt in
                        Text(fmt.displayName).tag(fmt)
                    }
                }
                .frame(maxWidth: 280)

                Text("Example: \(config.wrappedValue.namingFormat.exampleFilename)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if config.wrappedValue.namingFormat == .custom {
                HStack {
                    Text("Template")
                        .frame(width: 90, alignment: .leading)
                    TextField("{date} - {title}", text: config.customFormatTemplate)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                }
            }

            HStack(spacing: 16) {
                Picker("Date Source", selection: config.dateSource) {
                    ForEach(DateSource.allCases) { src in
                        Text(src.displayName).tag(src)
                    }
                }
                .frame(maxWidth: 320)

                Stepper(
                    "Max length: \(config.wrappedValue.maxFilenameLength)",
                    value: config.maxFilenameLength,
                    in: 40...180,
                    step: 10
                )
            }

            HStack(spacing: 12) {
                let modelSelection = Binding<String>(
                    get: { config.wrappedValue.modelOverride ?? "" },
                    set: { config.wrappedValue.modelOverride = $0.isEmpty ? nil : $0 }
                )

                Picker("Ollama Model", selection: modelSelection) {
                    Text("Use Default (\(model.config.globalSettings.defaultOllamaModel))").tag("")
                    Divider()
                    let chatModels = model.availableModels.filter { !$0.isEmbeddingModel }
                    ForEach(chatModels) { m in
                        Text(m.formattedSize.isEmpty ? m.name : "\(m.name) (\(m.formattedSize))")
                            .tag(m.name)
                    }
                    if let override = config.wrappedValue.modelOverride,
                       !override.isEmpty,
                       !chatModels.contains(where: { $0.name == override }) {
                        Text("\(override) (custom)").tag(override)
                    }
                }
                .frame(maxWidth: 380)

                Stepper(
                    "Inspect first \(config.wrappedValue.maxPagesToInspect) page(s)",
                    value: config.maxPagesToInspect,
                    in: 1...20
                )
            }

            HStack(spacing: 20) {
                Toggle("Skip if filename already starts with YYYY-MM-DD", isOn: config.skipIfAlreadyDated)
                Toggle("Vision image fallback if no text extracted", isOn: config.useVisionFallbackIfNoText)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Custom Naming Instructions (optional)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                TextEditor(text: config.customInstructions)
                    .font(.callout)
                    .frame(height: 58)
                    .padding(4)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.12), lineWidth: 1))
            }
        }
        .font(.subheadline)
    }

    private func moveCopyEditor(config: Binding<MoveCopyActionConfig>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Operation", selection: config.mode) {
                ForEach(TransferMode.allCases) { m in
                    Text(m.displayName).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 220)

            HStack(spacing: 8) {
                TextField("Destination folder (e.g. /Volumes/NAS/Archive/...)", text: config.destinationFolder)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.callout, design: .monospaced))

                Button("Choose…") {
                    if let chosen = model.pickFolder(
                        title: "Choose Destination Folder",
                        initialPath: config.wrappedValue.destinationFolder
                    ) {
                        config.wrappedValue.destinationFolder = chosen
                    }
                }
            }

            if config.wrappedValue.destinationFolder.hasPrefix("/Volumes/") {
                let comps = URL(fileURLWithPath: config.wrappedValue.destinationFolder).pathComponents
                if comps.count >= 3 {
                    let vol = "/Volumes/\(comps[2])"
                    if !FileManager.default.fileExists(atPath: vol) {
                        Label("Network share \(vol) is not currently mounted — FolderMonitor will safely report an error instead of creating a fake folder.", systemImage: "externaldrive.badge.exclamationmark")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }

            HStack(spacing: 16) {
                Picker("If file exists", selection: config.conflictPolicy) {
                    ForEach(ConflictPolicy.allCases) { policy in
                        Text(policy.displayName).tag(policy)
                    }
                }
                .frame(maxWidth: 300)

                Toggle("Create subfolder if missing", isOn: config.createDestinationIfMissing)
            }
        }
        .font(.subheadline)
    }

    private func shellScriptEditor(config: Binding<ShellScriptActionConfig>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Executed via /bin/zsh with file path in \"$1\" and env vars: $FM_FILE_PATH, $FM_ORIGINAL_PATH, $FM_FILE_NAME, $FM_FOLDER_PATH, $FM_RULE_NAME, $FM_OCR_PERFORMED, $FM_RENAMED")
                .font(.caption)
                .foregroundStyle(.secondary)

            TextEditor(text: config.script)
                .font(.system(.callout, design: .monospaced))
                .frame(height: 96)
                .padding(4)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.12), lineWidth: 1))

            HStack(spacing: 20) {
                Stepper("Timeout: \(config.wrappedValue.timeoutSeconds)s", value: config.timeoutSeconds, in: 5...600, step: 5)
                Toggle("Continue pipeline if script fails", isOn: config.continueOnError)
            }
        }
        .font(.subheadline)
    }

    private func notifyEditor(config: Binding<NotifyActionConfig>) -> some View {
        HStack(spacing: 20) {
            Toggle("Notify on completion", isOn: config.notifyOnSuccess)
            Toggle("Notify on error", isOn: config.notifyOnError)
            Toggle("Play sound", isOn: config.playSound)
        }
        .font(.subheadline)
    }
}
