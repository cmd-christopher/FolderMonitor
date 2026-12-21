import Foundation

public enum FilenameSanitizer {
    /// Checks if a filename stem already starts with YYYY-MM-DD followed by separator.
    public static func startsWithISODate(_ filename: String) -> Bool {
        let pattern = #"^\d{4}-\d{2}-\d{2}[\s_\-]"#
        return filename.range(of: pattern, options: .regularExpression) != nil
    }

    /// Validates and normalizes an ISO date (YYYY-MM-DD), returning nil if invalid.
    public static func normalizeISODate(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = trimmed.range(of: #"\d{4}-\d{2}-\d{2}"#, options: .regularExpression) else {
            return nil
        }
        let candidate = String(trimmed[match])
        let parts = candidate.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        let (year, month, day) = (parts[0], parts[1], parts[2])
        guard (1900...2100).contains(year), (1...12).contains(month), (1...31).contains(day) else {
            return nil
        }

        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.year = year
        comps.month = month
        comps.day = day
        guard comps.isValidDate else { return nil }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    public static func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// Sanitizes a title string so it is safe on macOS APFS, Synology DSM, SMB, and Windows.
    public static func sanitizeTitle(_ raw: String, replaceSpacesWithUnderscore: Bool = false) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip trailing .pdf or common extensions if the model echoed them
        for ext in [".pdf", ".png", ".jpg", ".jpeg", ".txt", ".docx"] {
            if text.lowercased().hasSuffix(ext) {
                text = String(text.dropLast(ext.count))
            }
        }

        // Remove path separators and filesystem-illegal characters
        let illegal = CharacterSet(charactersIn: "/:\\*?\"<>|\u{0000}\r\n\t")
        let parts = text.components(separatedBy: illegal)
        text = parts.joined(separator: " ")

        // Strip control characters
        text = String(text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })

        // Collapse repeated whitespace
        text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)

        // Trim leading/trailing punctuation noise
        let trimChars = CharacterSet(charactersIn: " ._-")
        text = text.trimmingCharacters(in: trimChars)

        if replaceSpacesWithUnderscore {
            text = text.replacingOccurrences(of: " ", with: "_")
            text = text.replacingOccurrences(of: #"_+"#, with: "_", options: .regularExpression)
            text = text.trimmingCharacters(in: CharacterSet(charactersIn: "_.-"))
        }

        return text
    }

    /// Builds a clean final filename (including extension) using the configured naming format.
    public static func buildFilename(
        title: String,
        dateString: String?,
        originalExtension: String,
        format: NamingFormat,
        customTemplate: String = "{date} - {title}",
        maxLength: Int = 100
    ) -> String {
        let cleanExt = originalExtension.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()
        let extSuffix = cleanExt.isEmpty ? "" : ".\(cleanExt)"

        let useUnderscores = (format == .dateUnderscoreTitle)
        var cleanTitle = sanitizeTitle(title, replaceSpacesWithUnderscore: useUnderscores)
        if cleanTitle.isEmpty {
            cleanTitle = "Scanned Document"
            if useUnderscores { cleanTitle = "Scanned_Document" }
        }

        let validDate = normalizeISODate(dateString)

        var stem: String
        switch format {
        case .dateDashTitle:
            if let validDate {
                // Avoid double-dating if title already begins with that date
                if cleanTitle.hasPrefix(validDate) {
                    stem = cleanTitle
                } else {
                    stem = "\(validDate) - \(cleanTitle)"
                }
            } else {
                stem = cleanTitle
            }
        case .dateUnderscoreTitle:
            if let validDate {
                if cleanTitle.hasPrefix(validDate) {
                    stem = cleanTitle
                } else {
                    stem = "\(validDate)_\(cleanTitle)"
                }
            } else {
                stem = cleanTitle
            }
        case .titleOnly:
            stem = cleanTitle
        case .custom:
            let template = customTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "{date} - {title}"
                : customTemplate
            var rendered = template
                .replacingOccurrences(of: "{title}", with: cleanTitle)
                .replacingOccurrences(of: "{date}", with: validDate ?? "")
            // Clean up empty separator artifacts if date was absent
            rendered = rendered.replacingOccurrences(of: #"^\s*[-_]+\s*"#, with: "", options: .regularExpression)
            rendered = sanitizeTitle(rendered, replaceSpacesWithUnderscore: false)
            stem = rendered.isEmpty ? cleanTitle : rendered
        }

        let clampedMax = max(20, maxLength)
        let maxStemLen = max(12, clampedMax - extSuffix.count)
        if stem.count > maxStemLen {
            let cutoffIndex = stem.index(stem.startIndex, offsetBy: maxStemLen)
            var truncated = String(stem[..<cutoffIndex])
            // Prefer cutting on a word boundary if reasonable
            if let lastSpace = truncated.lastIndex(where: { $0 == " " || $0 == "_" }),
               truncated.distance(from: truncated.startIndex, to: lastSpace) > maxStemLen / 2 {
                truncated = String(truncated[..<lastSpace])
            }
            stem = truncated.trimmingCharacters(in: CharacterSet(charactersIn: " ._-"))
        }

        return stem + extSuffix
    }

    /// Returns a collision-free URL inside `directory` (appending ` (2)`, ` (3)`, etc. if needed).
    public static func uniqueDestinationURL(
        directory: URL,
        proposedFilename: String,
        excludingCurrentURL: URL? = nil
    ) -> URL {
        let fm = FileManager.default
        let candidate = directory.appendingPathComponent(proposedFilename)
        let currentCanonical = excludingCurrentURL?.resolvingSymlinksInPath().standardizedFileURL.path

        if candidate.resolvingSymlinksInPath().standardizedFileURL.path == currentCanonical {
            return candidate
        }
        if !fm.fileExists(atPath: candidate.path) {
            return candidate
        }

        let ext = candidate.pathExtension
        let stem = candidate.deletingPathExtension().lastPathComponent

        for idx in 2...999 {
            let nextName = ext.isEmpty ? "\(stem) (\(idx))" : "\(stem) (\(idx)).\(ext)"
            let nextURL = directory.appendingPathComponent(nextName)
            if nextURL.resolvingSymlinksInPath().standardizedFileURL.path == currentCanonical {
                return nextURL
            }
            if !fm.fileExists(atPath: nextURL.path) {
                return nextURL
            }
        }

        let fallback = ext.isEmpty ? "\(stem) (\(UUID().uuidString.prefix(6)))" : "\(stem) (\(UUID().uuidString.prefix(6))).\(ext)"
        return directory.appendingPathComponent(fallback)
    }
}
