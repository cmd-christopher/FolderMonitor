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

public struct PersistedProcessedState: Codable, Sendable {
    /// Per rule UUID -> set of canonical paths or inodes known to be handled
    public var processedPathsByRule: [String: Set<String>]
    public var processedInodesByRule: [String: Set<UInt64>]

    public init(
        processedPathsByRule: [String: Set<String>] = [:],
        processedInodesByRule: [String: Set<UInt64>] = [:]
    ) {
        self.processedPathsByRule = processedPathsByRule
        self.processedInodesByRule = processedInodesByRule
    }
}

public actor ProcessedStateStore {
    private let paths: AppStoragePaths
    private var persisted: PersistedProcessedState
    /// In-memory baseline captured when a rule starts watching (prevents auto-processing existing files)
    private var baselinePathsByRule: [UUID: Set<String>] = [:]
    private var baselineInodesByRule: [UUID: Set<UInt64>] = [:]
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

    public func captureBaseline(for rule: WatchedFolderRule) {
        let folderURL = URL(fileURLWithPath: rule.expandedFolderPath).resolvingSymlinksInPath()
        var pathsSet: Set<String> = []
        var inodesSet: Set<UInt64> = []

        let fm = FileManager.default
        let options: FileManager.DirectoryEnumerationOptions = rule.includeSubfolders
            ? [.skipsPackageDescendants]
            : [.skipsSubdirectoryDescendants, .skipsPackageDescendants]

        if let enumerator = fm.enumerator(
            at: folderURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: options
        ) {
            while let next = enumerator.nextObject() as? URL {
                guard (try? next.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                if let ident = FileIdentity.inspect(url: next) {
                    pathsSet.insert(ident.canonicalPath)
                    if let inode = ident.inode {
                        inodesSet.insert(inode)
                    }
                }
            }
        }

        baselinePathsByRule[rule.id] = pathsSet
        baselineInodesByRule[rule.id] = inodesSet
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
        let ident = FileIdentity.inspect(url: url)
        let key = ruleID.uuidString

        if baselinePathsByRule[ruleID]?.contains(path) == true {
            return false
        }
        if let inode = ident?.inode, baselineInodesByRule[ruleID]?.contains(inode) == true {
            return false
        }
        if persisted.processedPathsByRule[key]?.contains(path) == true {
            return false
        }
        if let inode = ident?.inode, persisted.processedInodesByRule[key]?.contains(inode) == true {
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

    public func markProcessed(urls: [URL], ruleID: UUID) {
        let key = ruleID.uuidString
        var pathSet = persisted.processedPathsByRule[key] ?? []
        var inodeSet = persisted.processedInodesByRule[key] ?? []

        for url in urls {
            let path = canonical(url)
            pathSet.insert(path)
            if let ident = FileIdentity.inspect(url: url), let inode = ident.inode {
                inodeSet.insert(inode)
            }
        }

        // Bound persisted sets to keep file small
        if pathSet.count > 5000 {
            pathSet = Set(pathSet.prefix(4000))
        }
        if inodeSet.count > 5000 {
            inodeSet = Set(inodeSet.prefix(4000))
        }

        persisted.processedPathsByRule[key] = pathSet
        persisted.processedInodesByRule[key] = inodeSet
        savePersisted()
    }

    public func clearProcessedHistory(for ruleID: UUID) {
        let key = ruleID.uuidString
        persisted.processedPathsByRule.removeValue(forKey: key)
        persisted.processedInodesByRule.removeValue(forKey: key)
        savePersisted()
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
