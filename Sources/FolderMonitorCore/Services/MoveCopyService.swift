import Foundation

public enum MoveCopyOutcome: Sendable {
    case moved(from: URL, to: URL)
    case copied(from: URL, to: URL)
    case skipped(reason: String)
    case dryRunWouldTransfer(mode: TransferMode, destinationURL: URL)
}

public enum MoveCopyError: Error, LocalizedError, Sendable {
    case emptyDestination
    case unmountedVolume(String)
    case missingDestination(String)
    case transferFailed(String)

    public var errorDescription: String? {
        switch self {
        case .emptyDestination:
            return "Destination folder is not configured."
        case .unmountedVolume(let vol):
            return "Destination volume '\(vol)' is not mounted. Mount the share before moving files."
        case .missingDestination(let path):
            return "Destination folder does not exist: \(path)"
        case .transferFailed(let msg):
            return msg
        }
    }
}

public struct MoveCopyService: Sendable {
    public init() {}

    public func run(
        fileURL: URL,
        config: MoveCopyActionConfig,
        dryRun: Bool = false,
        onBeforeTransfer: (@Sendable (URL, URL) async -> Void)? = nil
    ) async throws -> MoveCopyOutcome {
        let rawDest = config.destinationFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawDest.isEmpty else {
            throw MoveCopyError.emptyDestination
        }

        let expanded = (rawDest as NSString).expandingTildeInPath
        let destDirURL = URL(fileURLWithPath: expanded, isDirectory: true)
        let fm = FileManager.default

        // Safety guard for network shares under /Volumes/<ShareName>: never create fake local mountpoints
        if expanded.hasPrefix("/Volumes/") {
            let comps = destDirURL.pathComponents
            if comps.count >= 3 {
                let volumeRoot = "/Volumes/\(comps[2])"
                var isVolDir: ObjCBool = false
                if !fm.fileExists(atPath: volumeRoot, isDirectory: &isVolDir) || !isVolDir.boolValue {
                    throw MoveCopyError.unmountedVolume(volumeRoot)
                }
            }
        }

        var isDir: ObjCBool = false
        if !fm.fileExists(atPath: expanded, isDirectory: &isDir) {
            if config.createDestinationIfMissing {
                if !dryRun {
                    try fm.createDirectory(at: destDirURL, withIntermediateDirectories: true)
                }
            } else {
                throw MoveCopyError.missingDestination(expanded)
            }
        } else if !isDir.boolValue {
            throw MoveCopyError.transferFailed("Destination path is a file, not a folder: \(expanded)")
        }

        let sourceCanonical = fileURL.resolvingSymlinksInPath().standardizedFileURL
        let destCanonicalDir = destDirURL.resolvingSymlinksInPath().standardizedFileURL
        if sourceCanonical.deletingLastPathComponent().path == destCanonicalDir.path {
            return .skipped(reason: "File is already in the destination folder.")
        }

        let proposedURL = destDirURL.appendingPathComponent(fileURL.lastPathComponent)
        let finalDestURL: URL

        if fm.fileExists(atPath: proposedURL.path) {
            switch config.conflictPolicy {
            case .skip:
                return .skipped(reason: "File already exists at destination: \(proposedURL.lastPathComponent)")
            case .renameWithNumber:
                finalDestURL = FilenameSanitizer.uniqueDestinationURL(
                    directory: destDirURL,
                    proposedFilename: fileURL.lastPathComponent
                )
            case .overwrite:
                finalDestURL = proposedURL
            }
        } else {
            finalDestURL = proposedURL
        }

        if dryRun {
            return .dryRunWouldTransfer(mode: config.mode, destinationURL: finalDestURL)
        }

        if let onBeforeTransfer {
            await onBeforeTransfer(fileURL, finalDestURL)
        }

        do {
            if config.conflictPolicy == .overwrite && fm.fileExists(atPath: finalDestURL.path) {
                try fm.removeItem(at: finalDestURL)
            }
            switch config.mode {
            case .move:
                try fm.moveItem(at: fileURL, to: finalDestURL)
                return .moved(from: fileURL, to: finalDestURL)
            case .copy:
                try fm.copyItem(at: fileURL, to: finalDestURL)
                return .copied(from: fileURL, to: finalDestURL)
            }
        } catch {
            throw MoveCopyError.transferFailed("Failed to \(config.mode.rawValue) file: \(error.localizedDescription)")
        }
    }
}
