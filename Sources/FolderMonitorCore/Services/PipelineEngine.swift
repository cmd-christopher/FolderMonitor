import Foundation

public struct PipelineEngine: Sendable {
    public let ocrService: any OCRServiceProtocol
    public let smartRenameService: SmartRenameService
    public let moveCopyService: MoveCopyService
    public let shellScriptService: ShellScriptService
    public let notificationService: any NotificationServiceProtocol

    public init(
        ocrService: any OCRServiceProtocol = OCRService(),
        smartRenameService: SmartRenameService = SmartRenameService(),
        moveCopyService: MoveCopyService = MoveCopyService(),
        shellScriptService: ShellScriptService = ShellScriptService(),
        notificationService: any NotificationServiceProtocol = NotificationService()
    ) {
        self.ocrService = ocrService
        self.smartRenameService = smartRenameService
        self.moveCopyService = moveCopyService
        self.shellScriptService = shellScriptService
        self.notificationService = notificationService
    }

    public func execute(
        fileURL: URL,
        rule: WatchedFolderRule,
        globalSettings: GlobalSettings,
        dryRun: Bool = false,
        onBeforeFileMutation: (@Sendable ([URL]) async -> Void)? = nil
    ) async -> ActivityRecord {
        let originalURL = fileURL.resolvingSymlinksInPath().standardizedFileURL
        var currentURL = originalURL
        var record = ActivityRecord(
            ruleID: rule.id,
            ruleName: rule.name,
            originalPath: originalURL.path,
            currentPath: originalURL.path,
            status: .running,
            summary: dryRun ? "Previewing actions..." : "Running actions...",
            isDryRun: dryRun
        )

        var ocrPerformed = false
        var wasRenamed = false
        var hadFailure = false
        var hadWarning = false
        var executedMeaningfulStep = false
        var pendingNotifyConfigs: [NotifyActionConfig] = []

        for action in rule.actions where action.isEnabled {
            let stepStart = Date()

            switch action.kind {
            case .notify(let notifyCfg):
                pendingNotifyConfigs.append(notifyCfg)
                continue

            case .ocrPDF(let ocrCfg):
                do {
                    let outcome = try await ocrService.processPDF(
                        at: currentURL,
                        config: ocrCfg,
                        dryRun: dryRun,
                        onBeforeReplace: { target in
                            if let onBeforeFileMutation {
                                await onBeforeFileMutation([target])
                            }
                        }
                    )
                    let dur = Date().timeIntervalSince(stepStart)
                    switch outcome {
                    case .performed(let analysis, let details):
                        ocrPerformed = true
                        executedMeaningfulStep = true
                        record.stepResults.append(ActionStepResult(
                            actionTitle: action.kind.title,
                            status: .succeeded,
                            summary: details,
                            details: "Pages: \(analysis.pageCount), previously missing text on \(analysis.pagesWithoutText.count) page(s).",
                            durationSeconds: dur
                        ))
                    case .skippedAlreadySearchable(let analysis):
                        record.stepResults.append(ActionStepResult(
                            actionTitle: action.kind.title,
                            status: .skipped,
                            summary: "Already searchable (\(analysis.totalChars) chars across \(analysis.pageCount) page(s))",
                            durationSeconds: dur
                        ))
                    case .skippedNotPDF:
                        record.stepResults.append(ActionStepResult(
                            actionTitle: action.kind.title,
                            status: .skipped,
                            summary: "Skipped (not a PDF file)",
                            durationSeconds: dur
                        ))
                    case .dryRunWouldPerform(let analysis):
                        executedMeaningfulStep = true
                        record.stepResults.append(ActionStepResult(
                            actionTitle: action.kind.title,
                            status: .succeeded,
                            summary: "Would OCR \(analysis.pagesWithoutText.count)/\(analysis.pageCount) page(s)",
                            durationSeconds: dur
                        ))
                    }
                } catch {
                    hadFailure = true
                    record.stepResults.append(ActionStepResult(
                        actionTitle: action.kind.title,
                        status: .failed,
                        summary: error.localizedDescription,
                        durationSeconds: Date().timeIntervalSince(stepStart)
                    ))
                    break
                }

            case .smartRename(let renameCfg):
                do {
                    let outcome = try await smartRenameService.run(
                        fileURL: currentURL,
                        actionConfig: renameCfg,
                        globalSettings: globalSettings,
                        dryRun: dryRun,
                        onBeforeRename: { from, to in
                            if let onBeforeFileMutation {
                                await onBeforeFileMutation([from, to])
                            }
                        }
                    )
                    let dur = Date().timeIntervalSince(stepStart)
                    switch outcome {
                    case .renamed(let from, let to, let suggestion):
                        currentURL = to
                        wasRenamed = true
                        executedMeaningfulStep = true
                        record.currentPath = to.path
                        record.transforms.append(FileTransformRecord(kind: .rename, fromPath: from.path, toPath: to.path))
                        let detail = [suggestion.documentType.map { "Type: \($0)" }, suggestion.reasoning]
                            .compactMap { $0 }
                            .joined(separator: " · ")
                        record.stepResults.append(ActionStepResult(
                            actionTitle: action.kind.title,
                            status: .succeeded,
                            summary: "Renamed to \(to.lastPathComponent)",
                            details: detail.isEmpty ? nil : detail,
                            durationSeconds: dur
                        ))
                    case .dryRunSuggested(let proposedURL, let suggestion):
                        executedMeaningfulStep = true
                        record.currentPath = proposedURL.path
                        let detail = [suggestion.documentType.map { "Type: \($0)" }, suggestion.reasoning]
                            .compactMap { $0 }
                            .joined(separator: " · ")
                        record.stepResults.append(ActionStepResult(
                            actionTitle: action.kind.title,
                            status: .succeeded,
                            summary: "Would rename to \(proposedURL.lastPathComponent)",
                            details: detail.isEmpty ? nil : detail,
                            durationSeconds: dur
                        ))
                    case .skipped(let reason):
                        record.stepResults.append(ActionStepResult(
                            actionTitle: action.kind.title,
                            status: .skipped,
                            summary: reason,
                            durationSeconds: dur
                        ))
                    }
                } catch {
                    hadFailure = true
                    record.stepResults.append(ActionStepResult(
                        actionTitle: action.kind.title,
                        status: .failed,
                        summary: error.localizedDescription,
                        durationSeconds: Date().timeIntervalSince(stepStart)
                    ))
                    break
                }

            case .moveOrCopy(let moveCfg):
                do {
                    let outcome = try await moveCopyService.run(
                        fileURL: currentURL,
                        config: moveCfg,
                        dryRun: dryRun,
                        onBeforeTransfer: { from, to in
                            if let onBeforeFileMutation {
                                await onBeforeFileMutation([from, to])
                            }
                        }
                    )
                    let dur = Date().timeIntervalSince(stepStart)
                    switch outcome {
                    case .moved(let from, let to):
                        currentURL = to
                        executedMeaningfulStep = true
                        record.currentPath = to.path
                        record.transforms.append(FileTransformRecord(kind: .move, fromPath: from.path, toPath: to.path))
                        record.stepResults.append(ActionStepResult(
                            actionTitle: action.kind.title,
                            status: .succeeded,
                            summary: "Moved to \((to.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)",
                            details: to.path,
                            durationSeconds: dur
                        ))
                    case .copied(let from, let to):
                        executedMeaningfulStep = true
                        record.transforms.append(FileTransformRecord(kind: .copy, fromPath: from.path, toPath: to.path))
                        record.stepResults.append(ActionStepResult(
                            actionTitle: action.kind.title,
                            status: .succeeded,
                            summary: "Copied to \((to.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)",
                            details: to.path,
                            durationSeconds: dur
                        ))
                    case .skipped(let reason):
                        record.stepResults.append(ActionStepResult(
                            actionTitle: action.kind.title,
                            status: .skipped,
                            summary: reason,
                            durationSeconds: dur
                        ))
                    case .dryRunWouldTransfer(let mode, let destURL):
                        executedMeaningfulStep = true
                        record.stepResults.append(ActionStepResult(
                            actionTitle: action.kind.title,
                            status: .succeeded,
                            summary: "Would \(mode.rawValue) to \((destURL.path as NSString).abbreviatingWithTildeInPath)",
                            durationSeconds: dur
                        ))
                    }
                } catch {
                    hadFailure = true
                    record.stepResults.append(ActionStepResult(
                        actionTitle: action.kind.title,
                        status: .failed,
                        summary: error.localizedDescription,
                        durationSeconds: Date().timeIntervalSince(stepStart)
                    ))
                    break
                }

            case .runShellScript(let scriptCfg):
                do {
                    let outcome = try await shellScriptService.run(
                        config: scriptCfg,
                        context: ShellScriptContext(
                            currentFileURL: currentURL,
                            originalFileURL: originalURL,
                            ruleName: rule.name,
                            ocrPerformed: ocrPerformed,
                            wasRenamed: wasRenamed
                        ),
                        dryRun: dryRun
                    )
                    executedMeaningfulStep = true
                    let outputDetails = [outcome.stdout, outcome.stderr]
                        .filter { !$0.isEmpty }
                        .joined(separator: "\n")
                    record.stepResults.append(ActionStepResult(
                        actionTitle: action.kind.title,
                        status: .succeeded,
                        summary: dryRun ? "Would run shell script" : "Script exited 0",
                        details: outputDetails.isEmpty ? nil : String(outputDetails.prefix(600)),
                        durationSeconds: Date().timeIntervalSince(stepStart)
                    ))
                } catch {
                    if scriptCfg.continueOnError {
                        hadWarning = true
                        record.stepResults.append(ActionStepResult(
                            actionTitle: action.kind.title,
                            status: .failed,
                            summary: "\(error.localizedDescription) (continued)",
                            durationSeconds: Date().timeIntervalSince(stepStart)
                        ))
                    } else {
                        hadFailure = true
                        record.stepResults.append(ActionStepResult(
                            actionTitle: action.kind.title,
                            status: .failed,
                            summary: error.localizedDescription,
                            durationSeconds: Date().timeIntervalSince(stepStart)
                        ))
                        break
                    }
                }
            }

            if hadFailure {
                break
            }
        }

        record.finishedAt = Date()

        if hadFailure {
            record.status = .failed
            let errSummary = record.stepResults.last(where: { $0.status == .failed })?.summary ?? "Action failed"
            record.summary = errSummary
        } else if hadWarning {
            record.status = .completedWithWarnings
            record.summary = buildSuccessSummary(record: record, ocrPerformed: ocrPerformed, wasRenamed: wasRenamed)
        } else if !executedMeaningfulStep {
            record.status = .skipped
            record.summary = record.stepResults.map(\.summary).joined(separator: " · ")
            if record.summary.isEmpty {
                record.summary = "No changes needed"
            }
        } else {
            record.status = .completed
            record.summary = buildSuccessSummary(record: record, ocrPerformed: ocrPerformed, wasRenamed: wasRenamed)
        }

        // Dispatch configured notifications unless dry-run or globally muted
        if !dryRun && globalSettings.notificationsEnabled && !pendingNotifyConfigs.isEmpty {
            let shouldNotify: Bool
            let playSound: Bool
            if hadFailure {
                let matching = pendingNotifyConfigs.filter(\.notifyOnError)
                shouldNotify = !matching.isEmpty
                playSound = matching.contains(where: \.playSound)
            } else if executedMeaningfulStep {
                let matching = pendingNotifyConfigs.filter(\.notifyOnSuccess)
                shouldNotify = !matching.isEmpty
                playSound = matching.contains(where: \.playSound)
            } else {
                shouldNotify = false
                playSound = false
            }

            if shouldNotify {
                let title = hadFailure ? "FolderMonitor: Error" : "FolderMonitor: \(rule.name)"
                let subtitle = record.currentFilename
                await notificationService.notify(
                    title: title,
                    subtitle: subtitle,
                    body: record.summary,
                    sound: playSound
                )
            }
        }

        return record
    }

    private func buildSuccessSummary(record: ActivityRecord, ocrPerformed: Bool, wasRenamed: Bool) -> String {
        var parts: [String] = []
        if ocrPerformed {
            parts.append("OCR complete")
        }
        if wasRenamed {
            parts.append("Renamed → \(record.currentFilename)")
        }
        if record.wasMoved {
            let dest = URL(fileURLWithPath: record.currentPath).deletingLastPathComponent().lastPathComponent
            parts.append("Moved to \(dest)")
        }
        if parts.isEmpty {
            return record.stepResults
                .filter { $0.status == .succeeded }
                .map(\.summary)
                .joined(separator: " · ")
        }
        return parts.joined(separator: " · ")
    }
}
