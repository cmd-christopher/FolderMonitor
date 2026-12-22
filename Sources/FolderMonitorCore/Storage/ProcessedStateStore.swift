import Foundation

public struct FileIdentity: Codable, Hashable, Sendable {
    public let canonicalPath: String
    public let inode: UInt64?
    public let fileSize: UInt64?
    public let modificationTime: TimeInterval?

    public init(canonicalPath: String, inode: UInt64?, fileSize: UInt64?, modificationTime: TimeInterval?) {
        self.canonicalPath = canonicalPath
        self.inode = inode
        self.fileSize = fileSize
        self.modificationTime = modificationTime
    }

    public static func inspect(url: URL) -> FileIdentity? {
        let standardized = url.resolvingSymlinksInPath().standardizedFileURL
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: standardized.path) else {
            return nil
        }
        let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value
        let size = (attrs[.size] as? NSNumber)?.uint64Value
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970
        return FileIdentity(canonicalPath: standardized.path, inode: inode, fileSize: size, modificationTime: mtime)
    }
}

/// What a rule was watching when its known files were recorded.
public struct WatchScope: Codable, Equatable, Sendable {
    public var folderPath: String
    public var includeSubfolders: Bool
    public var fileFilter: FileFilter

    /// Whether a file would have been picked up automatically under this scope.
    func covers(_ url: URL, folderPath currentFolder: String) -> Bool {
        guard folderPath == currentFolder, fileFilter.matches(fileURL: url) else { return false }
        return includeSubfolders || url.deletingLastPathComponent().path == folderPath
    }
}

public struct RuleFileState: Codable, Equatable, Sendable {
    /// Nil until the rule has started watching; a nil scope means everything present counts as existing.
    public var scope: WatchScope?
    /// Canonical path -> inode (0 if unknown) of files that must not be auto-processed.
    public var knownFiles: [String: UInt64] = [:]
}

public struct PersistedProcessedState: Codable, Equatable, Sendable {
    public var rules: [String: RuleFileState] = [:]
}

/// Remembers, across launches, which files each rule has already seen. Anything else in a watched
/// folder is a new arrival, including files that showed up while the app was off or paused.
public actor ProcessedStateStore {
    private let paths: AppStoragePaths
    private var persisted: PersistedProcessedState
    /// Short-lived self-mutation suppression so our own OCR/rename/undo writes never re-trigger watchers
    private var suppressedPaths: [String: Date] = [:]
    private var suppressedInodes: [UInt64: Date] = [:]
    /// Currently queued or actively running files per rule
    private var inFlightPaths: Set<String> = []

    public init(paths: AppStoragePaths = AppStoragePaths()) {
        self.paths = paths
        let url = paths.stateFileURL
        if FileManager.default.fileExists(atPath: url.path),
           let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(PersistedProcessedState.self, from: data) {
            self.persisted = decoded
        } else {
            self.persisted = PersistedProcessedState()
        }
    }

    private func canonical(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// Reconciles the known files with what is in the folder now. The first time a rule watches a folder,
    /// everything present is known; later, matching files that aren't known yet are left as new arrivals.
    /// Returns false if the folder can't be listed, in which case nothing is changed.
    @discardableResult
    public func captureBaseline(for rule: WatchedFolderRule) -> Bool {
        let folderURL = URL(fileURLWithPath: rule.expandedFolderPath).resolvingSymlinksInPath().standardizedFileURL
        let fm = FileManager.default
        guard (try? fm.contentsOfDirectory(atPath: folderURL.path)) != nil else { return false }

        let options: FileManager.DirectoryEnumerationOptions = rule.includeSubfolders
            ? [.skipsPackageDescendants]
            : [.skipsSubdirectoryDescendants, .skipsPackageDescendants]
        var listingComplete = true
        guard let enumerator = fm.enumerator(
            at: folderURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: options,
            errorHandler: { _, _ in
                listingComplete = false
                return true
            }
        ) else { return false }

        var present: [String: UInt64] = [:]
        while let next = enumerator.nextObject() as? URL {
            guard (try? next.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  let ident = FileIdentity.inspect(url: next) else { continue }
            present[ident.canonicalPath] = ident.inode ?? 0
        }

        let key = rule.id.uuidString
        var state = persisted.rules[key] ?? RuleFileState()
        let knownInodes = Set(state.knownFiles.values).subtracting([0])
        for (path, inode) in present {
            let isKnown = state.knownFiles[path] != nil || knownInodes.contains(inode)
            let isNewArrival = state.scope?.covers(URL(fileURLWithPath: path), folderPath: folderURL.path) ?? false
            if isKnown || !isNewArrival {
                state.knownFiles[path] = inode
            }
        }
        // Forget files that are gone so their names can be reused. An empty listing may just be a
        // share that isn't ready, so it is not treated as "everything was deleted".
        if listingComplete && !present.isEmpty {
            state.knownFiles = state.knownFiles.filter { present[$0.key] != nil }
        }
        state.scope = WatchScope(
            folderPath: folderURL.path,
            includeSubfolders: rule.includeSubfolders,
            fileFilter: rule.fileFilter
        )
        update(key, to: state)
        return true
    }

    /// Makes the next `captureBaseline` treat everything present as existing (used when a rule is turned off).
    public func resetBaseline(for ruleID: UUID) {
        let key = ruleID.uuidString
        guard var state = persisted.rules[key], state.scope != nil else { return }
        state.scope = nil
        update(key, to: state)
    }

    public func forgetRule(_ ruleID: UUID) {
        update(ruleID.uuidString, to: nil)
    }

    private func update(_ key: String, to state: RuleFileState?) {
        guard persisted.rules[key] != state else { return }
        persisted.rules[key] = state
        savePersisted()
    }

    public func suppressMutation(urls: [URL], inodes: [UInt64] = [], ttlSeconds: TimeInterval = 30) {
        let expiry = Date().addingTimeInterval(ttlSeconds)
        for url in urls {
            let path = canonical(url)
            suppressedPaths[path] = expiry
            if let ident = FileIdentity.inspect(url: url), let inode = ident.inode {
                suppressedInodes[inode] = expiry
            }
        }
        for inode in inodes {
            suppressedInodes[inode] = expiry
        }
        pruneExpiredSuppressions()
    }

    public func isSuppressed(url: URL) -> Bool {
        pruneExpiredSuppressions()
        let path = canonical(url)
        let now = Date()
        if let expiry = suppressedPaths[path], expiry > now {
            return true
        }
        if let ident = FileIdentity.inspect(url: url), let inode = ident.inode,
           let expiry = suppressedInodes[inode], expiry > now {
            return true
        }
        return false
    }

    public func shouldAutoProcess(url: URL, ruleID: UUID) -> Bool {
        pruneExpiredSuppressions()
        let path = canonical(url)
        if inFlightPaths.contains(path) {
            return false
        }
        if isSuppressed(url: url) {
            return false
        }
        guard let state = persisted.rules[ruleID.uuidString] else { return true }
        if state.knownFiles[path] != nil {
            return false
        }
        if let inode = FileIdentity.inspect(url: url)?.inode, state.knownFiles.values.contains(inode) {
            return false
        }
        return true
    }

    public func markInFlight(url: URL) -> Bool {
        let path = canonical(url)
        return inFlightPaths.insert(path).inserted
    }

    public func clearInFlight(urls: [URL]) {
        for url in urls {
            inFlightPaths.remove(canonical(url))
        }
    }

    public func isInFlight(url: URL) -> Bool {
        inFlightPaths.contains(canonical(url))
    }

    /// Records a handled file at its final location. If it was renamed or moved, its old path is released
    /// so that a later file with the same name (e.g. a scanner reusing SCAN_0001.pdf) counts as new.
    public func markProcessed(finalURL: URL, originalURL: URL, ruleID: UUID) {
        let key = ruleID.uuidString
        var state = persisted.rules[key] ?? RuleFileState()
        let finalPath = canonical(finalURL)
        let originalPath = canonical(originalURL)
        if originalPath != finalPath {
            state.knownFiles.removeValue(forKey: originalPath)
        }
        state.knownFiles[finalPath] = FileIdentity.inspect(url: finalURL)?.inode ?? 0
        update(key, to: state)
    }

    private func pruneExpiredSuppressions() {
        let now = Date()
        suppressedPaths = suppressedPaths.filter { $0.value > now }
        suppressedInodes = suppressedInodes.filter { $0.value > now }
    }

    private func savePersisted() {
        do {
            try paths.ensureDirectoryExists()
            let data = try JSONEncoder().encode(persisted)
            try data.write(to: paths.stateFileURL, options: [.atomic])
        } catch {
            // Best-effort persistence; non-fatal
        }
    }
}
