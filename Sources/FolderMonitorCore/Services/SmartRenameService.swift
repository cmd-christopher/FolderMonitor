import Foundation

public enum SmartRenameOutcome: Sendable {
    case renamed(from: URL, to: URL, suggestion: RenameSuggestion)
    case dryRunSuggested(proposedURL: URL, suggestion: RenameSuggestion)
    case skipped(reason: String)
}

public enum SmartRenameError: Error, LocalizedError, Sendable {
    case missingModel
    case noReadableContent
    case renameFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingModel:
            return "No Ollama model is selected. Choose a model in Settings."
        case .noReadableContent:
            return "Could not extract text or preview image from the file."
        case .renameFailed(let msg):
            return msg
        }
    }
}

public struct SmartRenameService: Sendable {
    public let ollamaClient: any OllamaClientProtocol
    public let textExtractor: PDFTextExtractor

    public init(
        ollamaClient: any OllamaClientProtocol = OllamaClient(),
        textExtractor: PDFTextExtractor = PDFTextExtractor()
    ) {
        self.ollamaClient = ollamaClient
        self.textExtractor = textExtractor
    }

    public func run(
        fileURL: URL,
        actionConfig: SmartRenameActionConfig,
        globalSettings: GlobalSettings,
        dryRun: Bool = false,
        now: Date = Date(),
        onBeforeRename: (@Sendable (URL, URL) async -> Void)? = nil
    ) async throws -> SmartRenameOutcome {
        let currentFilename = fileURL.lastPathComponent

        if actionConfig.skipIfAlreadyDated && FilenameSanitizer.startsWithISODate(currentFilename) {
            return .skipped(reason: "Filename already starts with a YYYY-MM-DD date prefix.")
        }

        let chosenModel = (actionConfig.modelOverride?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
            $0.isEmpty ? nil : $0
        } ?? globalSettings.defaultOllamaModel.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !chosenModel.isEmpty else {
            throw SmartRenameError.missingModel
        }

        let extracted = await textExtractor.extractContent(
            from: fileURL,
            maxPages: actionConfig.maxPagesToInspect,
            includeVisionFallback: actionConfig.useVisionFallbackIfNoText
        )

        if extracted.text.isEmpty && extracted.firstPageImageBase64 == nil {
            throw SmartRenameError.noReadableContent
        }

        let suggestion = try await ollamaClient.suggestFilename(
            baseURL: globalSettings.ollamaBaseURL,
            model: chosenModel,
            extractedText: extracted.text,
            originalFilename: currentFilename,
            pageOneImageBase64: extracted.firstPageImageBase64,
            customInstructions: actionConfig.customInstructions,
            timeoutSeconds: TimeInterval(max(15, globalSettings.ollamaTimeoutSeconds))
        )

        let resolvedDate = resolveDateString(
            documentDate: suggestion.date,
            dateSource: actionConfig.dateSource,
            fileURL: fileURL,
            now: now
        )

        let proposedFilename = FilenameSanitizer.buildFilename(
            title: suggestion.title,
            dateString: resolvedDate,
            originalExtension: fileURL.pathExtension,
            format: actionConfig.namingFormat,
            customTemplate: actionConfig.customFormatTemplate,
            maxLength: actionConfig.maxFilenameLength
        )

        let directory = fileURL.deletingLastPathComponent()
        let destinationURL = FilenameSanitizer.uniqueDestinationURL(
            directory: directory,
            proposedFilename: proposedFilename,
            excludingCurrentURL: fileURL
        )

        if destinationURL.lastPathComponent == currentFilename {
            return .skipped(reason: "Suggested name matches existing filename (\(currentFilename)).")
        }

        if dryRun {
            return .dryRunSuggested(proposedURL: destinationURL, suggestion: suggestion)
        }

        if let onBeforeRename {
            await onBeforeRename(fileURL, destinationURL)
        }

        do {
            try FileManager.default.moveItem(at: fileURL, to: destinationURL)
        } catch {
            throw SmartRenameError.renameFailed("Failed to rename '\(currentFilename)' to '\(destinationURL.lastPathComponent)': \(error.localizedDescription)")
        }

        return .renamed(from: fileURL, to: destinationURL, suggestion: suggestion)
    }

    private func resolveDateString(
        documentDate: String?,
        dateSource: DateSource,
        fileURL: URL,
        now: Date
    ) -> String {
        let validDocDate = FilenameSanitizer.normalizeISODate(documentDate)
        let fileCreationDate: Date = {
            if let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path) {
                if let created = attrs[.creationDate] as? Date { return created }
                if let modified = attrs[.modificationDate] as? Date { return modified }
            }
            return now
        }()

        switch dateSource {
        case .documentDateOrToday:
            return validDocDate ?? FilenameSanitizer.formatDate(now)
        case .documentDateOrFileDate:
            return validDocDate ?? FilenameSanitizer.formatDate(fileCreationDate)
        case .alwaysToday:
            return FilenameSanitizer.formatDate(now)
        case .alwaysFileDate:
            return FilenameSanitizer.formatDate(fileCreationDate)
        }
    }
}
