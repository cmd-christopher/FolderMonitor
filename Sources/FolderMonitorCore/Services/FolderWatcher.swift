import Foundation
import CoreServices

public final class FolderWatcher: @unchecked Sendable {
    public let folderURL: URL
    public let includeSubfolders: Bool
    public let fallbackScanInterval: TimeInterval

    private let onCandidateURLs: @Sendable ([URL]) -> Void
    private let queue: DispatchQueue
    private let stateLock = NSLock()
    private var streamRef: FSEventStreamRef?
    private var fallbackTimer: DispatchSourceTimer?
    private var isRunning = false
    private let canonicalRootPath: String

    public init(
        folderURL: URL,
        includeSubfolders: Bool = false,
        fallbackScanInterval: TimeInterval = 10.0,
        onCandidateURLs: @escaping @Sendable ([URL]) -> Void
    ) {
        let resolved = folderURL.resolvingSymlinksInPath().standardizedFileURL
        self.folderURL = resolved
        self.canonicalRootPath = resolved.path
        self.includeSubfolders = includeSubfolders
        self.fallbackScanInterval = fallbackScanInterval
        self.onCandidateURLs = onCandidateURLs
        self.queue = DispatchQueue(label: "com.foldermonitor.watcher.\(UUID().uuidString)", qos: .utility)
    }

    deinit {
        stop()
    }

    public func start() {
        stateLock.lock()
        guard !isRunning else {
            stateLock.unlock()
            return
        }
        isRunning = true

        let pathsToWatch = [canonicalRootPath] as CFArray
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents |
            kFSEventStreamCreateFlagUseCFTypes |
            kFSEventStreamCreateFlagNoDefer
        )

        let callback: FSEventStreamCallback = { _, clientCallBackInfo, numEvents, eventPathsPointer, eventFlagsPointer, _ in
            guard let info = clientCallBackInfo else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            let cfArray = Unmanaged<CFArray>.fromOpaque(eventPathsPointer).takeUnretainedValue()
            guard let paths = cfArray as? [String] else { return }
            let flagsBuffer = UnsafeBufferPointer(start: eventFlagsPointer, count: numEvents)
            watcher.handleFSEvents(paths: paths, flags: Array(flagsBuffer))
        }

        if let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            pathsToWatch,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.35,
            flags
        ) {
            FSEventStreamSetDispatchQueue(stream, queue)
            FSEventStreamStart(stream)
            self.streamRef = stream
        }

        if fallbackScanInterval > 0 {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + fallbackScanInterval, repeating: fallbackScanInterval)
            timer.setEventHandler { [weak self] in
                self?.performDirectoryScan()
            }
            timer.resume()
            self.fallbackTimer = timer
        }

        stateLock.unlock()
    }

    public func stop() {
        stateLock.lock()
        guard isRunning else {
            stateLock.unlock()
            return
        }
        isRunning = false

        let stream = self.streamRef
        self.streamRef = nil

        let timer = self.fallbackTimer
        self.fallbackTimer = nil
        stateLock.unlock()

        timer?.cancel()

        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }

    public func triggerRescan() {
        queue.async { [weak self] in
            self?.performDirectoryScan()
        }
    }

    private func handleFSEvents(paths: [String], flags: [FSEventStreamEventFlags]) {
        var candidates: [URL] = []
        var needsFullScan = false

        let relevantMask = FSEventStreamEventFlags(
            kFSEventStreamEventFlagItemCreated |
            kFSEventStreamEventFlagItemRenamed |
            kFSEventStreamEventFlagItemModified |
            kFSEventStreamEventFlagItemInodeMetaMod
        )
        let rescanMask = FSEventStreamEventFlags(
            kFSEventStreamEventFlagMustScanSubDirs |
            kFSEventStreamEventFlagRootChanged
        )

        for (index, rawPath) in paths.enumerated() {
            let eventFlags = index < flags.count ? flags[index] : 0
            if (eventFlags & rescanMask) != 0 {
                needsFullScan = true
                continue
            }
            if (eventFlags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir)) != 0 {
                continue
            }
            if (eventFlags & relevantMask) == 0 {
                continue
            }

            let url = URL(fileURLWithPath: rawPath).resolvingSymlinksInPath().standardizedFileURL
            if isEligibleFile(url) {
                candidates.append(url)
            }
        }

        if needsFullScan {
            performDirectoryScan()
            return
        }

        if !candidates.isEmpty {
            let deduplicated = Array(NSOrderedSet(array: candidates).compactMap { $0 as? URL })
            onCandidateURLs(deduplicated)
        }
    }

    private func performDirectoryScan() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: canonicalRootPath) else { return }

        let options: FileManager.DirectoryEnumerationOptions = includeSubfolders
            ? [.skipsPackageDescendants]
            : [.skipsSubdirectoryDescendants, .skipsPackageDescendants]

        guard let enumerator = fm.enumerator(
            at: folderURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: options
        ) else { return }

        var found: [URL] = []
        while let url = enumerator.nextObject() as? URL {
            let standardized = url.resolvingSymlinksInPath().standardizedFileURL
            if isEligibleFile(standardized) {
                found.append(standardized)
            }
        }

        if !found.isEmpty {
            onCandidateURLs(found)
        }
    }

    private func isEligibleFile(_ url: URL) -> Bool {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else {
            return false
        }

        if !includeSubfolders {
            let parent = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
            guard parent == canonicalRootPath else { return false }
        } else {
            let prefix = canonicalRootPath.hasSuffix("/") ? canonicalRootPath : canonicalRootPath + "/"
            guard url.path.hasPrefix(prefix) else { return false }
        }

        return true
    }
}
