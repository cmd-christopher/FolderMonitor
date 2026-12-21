import SwiftUI
import FolderMonitorCore

struct RuleDetailView: View {
    @Bindable var model: AppModel
    @Binding var rule: WatchedFolderRule

    @State private var showingTestSheet = false
    @State private var showingProcessExistingConfirm = false
    @State private var existingFileCount = 0
    @State private var showingDeleteConfirm = false
    @State private var showAdvancedFilters = false
    @State private var extensionsText: String = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerCard
                folderAndFilterCard
                actionsSection
            }
            .padding(22)
        }
        .onAppear {
            syncExtensionsText()
        }
        .onChange(of: rule.id) { _, _ in
            syncExtensionsText()
        }
        .sheet(isPresented: $showingTestSheet) {
            RuleTestSheet(model: model, rule: rule)
        }
        .confirmationDialog(
            "Process \(existingFileCount) existing file\(existingFileCount == 1 ? "" : "s")?",
            isPresented: $showingProcessExistingConfirm,
            titleVisibility: .visible
        ) {
            Button("Process \(existingFileCount) File\(existingFileCount == 1 ? "" : "s")") {
                model.processExistingFiles(ruleID: rule.id)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This runs all enabled actions in \"\(rule.name)\" on matching files currently inside \(rule.abbreviatedFolderPath). Newly arriving files are always processed automatically.")
        }
        .confirmationDialog(
            "Delete rule \"\(rule.name)\"?",
            isPresented: $showingDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("Delete Rule", role: .destructive) {
                model.deleteRule(id: rule.id)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("FolderMonitor will stop watching this folder. Your files are not modified.")
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                TextField("Rule Name", text: $rule.name)
                    .textFieldStyle(.plain)
                    .font(.title2.weight(.semibold))

                Spacer()

                statusBadge

                Toggle("Enabled", isOn: $rule.isEnabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .help(rule.isEnabled ? "Rule is enabled" : "Rule is disabled")
            }

            HStack(spacing: 10) {
                Button {
                    showingTestSheet = true
                } label: {
                    Label("Test on Sample File…", systemImage: "flask")
                }
                .buttonStyle(.bordered)

                Button {
                    existingFileCount = model.countMatchingExistingFiles(for: rule)
                    if existingFileCount == 0 {
                        model.showBanner("No matching files currently in \(rule.abbreviatedFolderPath).")
                    } else {
                        showingProcessExistingConfirm = true
                    }
                } label: {
                    Label("Process Existing Files", systemImage: "play.circle")
                }
                .buttonStyle(.bordered)
                .disabled(!rule.folderExists)

                Spacer()

                Button(role: .destructive) {
                    showingDeleteConfirm = true
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.red)
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    private var statusBadge: some View {
        let (text, color): (String, Color) = {
            if model.config.globalSettings.isPaused {
                return ("Paused Globally", .orange)
            }
            if !rule.isEnabled {
                return ("Disabled", .secondary)
            }
            if !rule.folderExists {
                return ("Folder Not Found", .red)
            }
            if model.watcherStatuses[rule.id] == true {
                return ("Watching New Files", .green)
            }
            return ("Starting…", .orange)
        }()

        return HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.caption.weight(.medium))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(color.opacity(0.12), in: Capsule())
    }

    private var folderAndFilterCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Watched Folder & File Filter", systemImage: "folder")
                .font(.headline)

            HStack(spacing: 8) {
                TextField("/path/to/folder", text: $rule.folderPath)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))

                Button("Choose…") {
                    if let chosen = model.pickFolder(title: "Choose Watched Folder", initialPath: rule.folderPath) {
                        rule.folderPath = chosen
                    }
                }

                Button {
                    model.revealInFinder(path: rule.expandedFolderPath)
                } label: {
                    Image(systemName: "arrow.up.right.square")
                }
                .help("Reveal in Finder")
                .disabled(!rule.folderExists)
            }

            if !rule.folderExists && !rule.folderPath.isEmpty {
                Label("This folder does not currently exist on disk (or its volume is unmounted).", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack(spacing: 16) {
                Toggle("Include subfolders", isOn: $rule.includeSubfolders)
                Toggle("Ignore hidden & sync temp files", isOn: $rule.fileFilter.ignoreHiddenFiles)
            }
            .font(.subheadline)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Allowed Extensions")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    HStack(spacing: 6) {
                        presetChip("PDF only") { setExtensions(["pdf"]) }
                        presetChip("PDF + Images") { setExtensions(["pdf", "png", "jpg", "jpeg", "tiff"]) }
                        presetChip("All Files") { setExtensions([]) }
                    }
                }

                TextField("Comma-separated (e.g. pdf) — leave blank for all files", text: $extensionsText)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: extensionsText) { _, newValue in
                        let parsed = newValue
                            .split(separator: ",")
                            .map { FileFilter.normalizeExtension(String($0)) }
                            .filter { !$0.isEmpty }
                        if parsed != rule.fileFilter.allowedExtensions {
                            rule.fileFilter.allowedExtensions = parsed
                        }
                    }

                DisclosureGroup("Advanced Filter Options", isExpanded: $showAdvancedFilters) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Optional filename regex (leave blank to match all new arrivals):")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("e.g. ^(SCAN|IMG|Document)_.*", text: $rule.fileFilter.filenameRegex)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.callout, design: .monospaced))

                        Text("Automatically ignored: SynologyWorkingDirectory, .tmp, .part, .crdownload, .bak, .ocr_tmp, .DS_Store.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 6)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    private var actionsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Action Pipeline", systemImage: "list.number")
                        .font(.headline)
                    Text("Actions run in order from top to bottom whenever a new matching file finishes syncing.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                    Button {
                        rule.actions.append(.defaultOCR())
                    } label: {
                        Label("OCR PDF (if needed)", systemImage: "doc.text.viewfinder")
                    }
                    Button {
                        rule.actions.append(.defaultSmartRename())
                    } label: {
                        Label("Smart Rename with Ollama", systemImage: "sparkles")
                    }
                    Button {
                        rule.actions.append(.defaultMoveOrCopy())
                    } label: {
                        Label("Move or Copy File", systemImage: "folder.badge.plus")
                    }
                    Button {
                        rule.actions.append(.defaultShellScript())
                    } label: {
                        Label("Run Shell Script", systemImage: "terminal")
                    }
                    Button {
                        rule.actions.append(.defaultNotify())
                    } label: {
                        Label("macOS Notification", systemImage: "bell.badge")
                    }
                } label: {
                    Label("Add Action", systemImage: "plus")
                }
                .menuStyle(.borderedButton)
            }

            if rule.actions.isEmpty {
                VStack(spacing: 8) {
                    Text("No actions configured for this folder.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text("Use \"Add Action\" above to add OCR, Smart Rename, Move/Copy, Shell Script, or Notifications.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(24)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
            } else {
                ForEach(Array(rule.actions.enumerated()), id: \.element.id) { index, _ in
                    ActionEditorCard(
                        model: model,
                        action: $rule.actions[index],
                        stepNumber: index + 1,
                        canMoveUp: index > 0,
                        canMoveDown: index < rule.actions.count - 1,
                        onMoveUp: {
                            rule.actions.swapAt(index, index - 1)
                        },
                        onMoveDown: {
                            rule.actions.swapAt(index, index + 1)
                        },
                        onDelete: {
                            rule.actions.remove(at: index)
                        }
                    )
                }
            }
        }
    }

    private func presetChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.bordered)
            .controlSize(.mini)
    }

    private func setExtensions(_ exts: [String]) {
        rule.fileFilter.allowedExtensions = exts
        syncExtensionsText()
    }

    private func syncExtensionsText() {
        extensionsText = rule.fileFilter.allowedExtensions.joined(separator: ", ")
    }
}
