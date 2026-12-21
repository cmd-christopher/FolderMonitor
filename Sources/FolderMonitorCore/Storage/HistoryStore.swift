import Foundation

public actor HistoryStore {
    public let paths: AppStoragePaths
    public let maxRecords: Int
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(paths: AppStoragePaths = AppStoragePaths(), maxRecords: Int = 500) {
        self.paths = paths
        self.maxRecords = maxRecords

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    public func load() -> [ActivityRecord] {
        let url = paths.historyFileURL
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let records = try? decoder.decode([ActivityRecord].self, from: data)
        else {
            return []
        }
        return records
    }

    public func save(_ records: [ActivityRecord]) throws {
        try paths.ensureDirectoryExists()
        let trimmed = Array(records.prefix(maxRecords))
        let data = try encoder.encode(trimmed)
        try data.write(to: paths.historyFileURL, options: [.atomic])
    }
}
