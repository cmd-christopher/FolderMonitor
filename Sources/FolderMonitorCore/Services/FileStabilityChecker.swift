import Foundation
import PDFKit
import Darwin

public enum FileStabilityOutcome: Sendable, Equatable {
    case ready
    case vanished
    case timedOut(String)
    case cancelled
}

public struct FileStabilityChecker: Sendable {
    public let stabilityWaitSeconds: TimeInterval
    public let maxWaitSeconds: TimeInterval

    public init(stabilityWaitSeconds: TimeInterval = 2.5, maxWaitSeconds: TimeInterval = 90.0) {
        self.stabilityWaitSeconds = max(0.05, stabilityWaitSeconds)
        self.maxWaitSeconds = max(1.0, maxWaitSeconds)
    }

    public func waitUntilStable(fileURL: URL) async -> FileStabilityOutcome {
        let deadline = Date().addingTimeInterval(maxWaitSeconds)
        let pollStep = min(stabilityWaitSeconds, max(0.05, stabilityWaitSeconds / 2.0))
        var lastSnapshot: (size: UInt64, mtime: TimeInterval)?
        var stableSince: Date?

        while Date() < deadline {
            if Task.isCancelled {
                return .cancelled
            }

            let path = fileURL.path
            var st = stat()
            if lstat(path, &st) != 0 {
                return .vanished
            }

            // Skip non-regular files (directories, sockets, symlinks to dirs)
            if (st.st_mode & S_IFMT) != S_IFREG {
                return .vanished
            }

            let fileSize = UInt64(max(0, st.st_size))
            let isDataless = (st.st_flags & UInt32(SF_DATALESS)) != 0

            if isDataless {
                // Trigger download if managed by FileProvider / Synology Files On-Demand
                try? FileManager.default.startDownloadingUbiquitousItem(at: fileURL)
                stableSince = nil
                lastSnapshot = nil
                try? await Task.sleep(nanoseconds: UInt64(pollStep * 1_000_000_000))
                continue
            }

            let mtime = Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1_000_000_000.0

            if fileSize > 0 {
                if let prev = lastSnapshot, prev.size == fileSize && abs(prev.mtime - mtime) < 0.0001 {
                    let anchor = stableSince ?? Date()
                    if stableSince == nil {
                        stableSince = anchor
                    }
                    if Date().timeIntervalSince(anchor) >= stabilityWaitSeconds {
                        if Self.isFileReadableAndComplete(fileURL: fileURL) {
                            return .ready
                        }
                    }
                } else {
                    lastSnapshot = (fileSize, mtime)
                    stableSince = Date()
                }
            } else {
                lastSnapshot = nil
                stableSince = nil
            }

            try? await Task.sleep(nanoseconds: UInt64(pollStep * 1_000_000_000))
        }

        if FileManager.default.fileExists(atPath: fileURL.path) {
            return .timedOut("File did not stabilize within \(Int(maxWaitSeconds))s (may still be syncing or incomplete).")
        }
        return .vanished
    }

    public static func isFileReadableAndComplete(fileURL: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
            return false
        }
        defer { try? handle.close() }

        let ext = fileURL.pathExtension.lowercased()
        guard ext == "pdf" else {
            return true
        }

        // Verify PDF header (use isoLatin1 because PDF spec places >0x7F binary comment bytes right after %PDF-1.x)
        guard let headerData = try? handle.read(upToCount: 16),
              let headerStr = String(data: headerData, encoding: .isoLatin1),
              headerStr.contains("%PDF-") else {
            return false
        }

        // Verify EOF trailer in last 4KB, or fallback to PDFKit verification
        if let endOffset = try? handle.seekToEnd() {
            let tailSize: UInt64 = min(endOffset, 4096)
            if (try? handle.seek(toOffset: endOffset - tailSize)) != nil,
               let tailData = try? handle.read(upToCount: Int(tailSize)),
               let tailStr = String(data: tailData, encoding: .isoLatin1),
               tailStr.contains("%%EOF") {
                return true
            }
        }

        if let doc = PDFDocument(url: fileURL), doc.pageCount > 0 {
            return true
        }
        return false
    }
}
