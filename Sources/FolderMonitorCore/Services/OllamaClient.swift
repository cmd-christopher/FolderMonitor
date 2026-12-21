import Foundation

public struct OllamaModelInfo: Identifiable, Hashable, Codable, Sendable {
    public let name: String
    public let sizeBytes: Int64?

    public var id: String { name }

    public var isEmbeddingModel: Bool {
        let lower = name.lowercased()
        return lower.contains("embed") || lower.contains("bge-") || lower.contains("e5-")
    }

    public var formattedSize: String {
        guard let sizeBytes, sizeBytes > 0 else { return "" }
        let gb = Double(sizeBytes) / 1_000_000_000.0
        return String(format: "%.1f GB", gb)
    }

    public init(name: String, sizeBytes: Int64? = nil) {
        self.name = name
        self.sizeBytes = sizeBytes
    }
}

public struct RenameSuggestion: Codable, Hashable, Sendable {
    public let date: String?
    public let title: String
    public let documentType: String?
    public let confidence: String?
    public let reasoning: String?

    enum CodingKeys: String, CodingKey {
        case date
        case title
        case documentType = "document_type"
        case confidence
        case reasoning
    }

    public init(
        date: String? = nil,
        title: String,
        documentType: String? = nil,
        confidence: String? = nil,
        reasoning: String? = nil
    ) {
        self.date = date
        self.title = title
        self.documentType = documentType
        self.confidence = confidence
        self.reasoning = reasoning
    }
}

public enum OllamaClientError: Error, LocalizedError, Sendable {
    case invalidURL(String)
    case httpError(Int, String)
    case emptyResponse
    case invalidJSON(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let url): return "Invalid Ollama URL: \(url)"
        case .httpError(let code, let body): return "Ollama HTTP \(code): \(body.prefix(200))"
        case .emptyResponse: return "Ollama returned an empty response."
        case .invalidJSON(let detail): return "Could not parse Ollama naming suggestion: \(detail)"
        }
    }
}

public protocol OllamaClientProtocol: Sendable {
    func listModels(baseURL: String) async throws -> [OllamaModelInfo]
    func suggestFilename(
        baseURL: String,
        model: String,
        extractedText: String,
        originalFilename: String,
        pageOneImageBase64: String?,
        customInstructions: String,
        timeoutSeconds: TimeInterval
    ) async throws -> RenameSuggestion
}

public struct OllamaClient: OllamaClientProtocol, Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func listModels(baseURL: String) async throws -> [OllamaModelInfo] {
        let url = try buildEndpoint(baseURL: baseURL, path: "/api/tags")
        var req = URLRequest(url: url)
        req.timeoutInterval = 10

        let (data, response) = try await session.data(for: req)
        try validateHTTP(response: response, data: data)

        struct TagsResponse: Decodable {
            struct ModelEntry: Decodable {
                let name: String
                let size: Int64?
            }
            let models: [ModelEntry]?
        }

        let decoded = try JSONDecoder().decode(TagsResponse.self, from: data)
        let list = (decoded.models ?? []).map { OllamaModelInfo(name: $0.name, sizeBytes: $0.size) }
        return list.sorted { lhs, rhs in
            if lhs.isEmbeddingModel != rhs.isEmbeddingModel {
                return !lhs.isEmbeddingModel
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    public func suggestFilename(
        baseURL: String,
        model: String,
        extractedText: String,
        originalFilename: String,
        pageOneImageBase64: String?,
        customInstructions: String,
        timeoutSeconds: TimeInterval = 120
    ) async throws -> RenameSuggestion {
        let url = try buildEndpoint(baseURL: baseURL, path: "/api/chat")

        let systemPrompt = """
        You rename scanned personal and household PDF documents clearly and concisely.
        Return ONLY a valid JSON object matching this exact schema:
        {
          "date": "YYYY-MM-DD" or null,
          "title": "Concise descriptive title without file extension",
          "document_type": "e.g. Statement, Invoice, Receipt, Policy, EOB, Tax Form, Letter, Medical Record",
          "confidence": "high" | "medium" | "low",
          "reasoning": "One brief sentence"
        }

        Rules:
        1. Extract the primary document date (statement date, invoice date, service date, letter date, or billing date) as YYYY-MM-DD. Do NOT use someone's date of birth or an unrelated historical date. If no clear document date is present, set "date" to null.
        2. "title" must be 2 to 8 words in Title Case naming the issuer/organization/person (if helpful) and the document subject/type (for example: "State Farm Auto Insurance Policy", "IRS Form 1099-INT", "Quest Diagnostics Lab Results", "Duke Energy Electric Bill").
        3. NEVER include sensitive identifiers in the title: no SSN, full account numbers, routing numbers, credit card numbers, license numbers, or VINs.
        4. NEVER include the date inside "title", and NEVER include ".pdf" or path slashes in "title".
        """

        var userParts: [String] = []
        userParts.append("Original filename: \(originalFilename)")
        let trimmedExtra = customInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedExtra.isEmpty {
            userParts.append("Additional naming instructions: \(trimmedExtra)")
        }
        if !extractedText.isEmpty {
            userParts.append("Document text excerpt:\n\"\"\"\n\(extractedText)\n\"\"\"")
        } else if pageOneImageBase64 != nil {
            userParts.append("No text layer was extracted. Inspect the attached first-page image to determine the document date and descriptive title.")
        } else {
            userParts.append("No text could be extracted. Suggest the cleanest possible fallback title based on the filename.")
        }

        var userMessage: [String: Any] = [
            "role": "user",
            "content": userParts.joined(separator: "\n\n")
        ]
        if let pageOneImageBase64, !pageOneImageBase64.isEmpty {
            userMessage["images"] = [pageOneImageBase64]
        }

        let payload: [String: Any] = [
            "model": model,
            "stream": false,
            "think": false,
            "format": "json",
            "options": [
                "temperature": 0.1,
                "num_predict": 256
            ],
            "messages": [
                ["role": "system", "content": systemPrompt],
                userMessage
            ]
        ]

        let body = try JSONSerialization.data(withJSONObject: payload)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = max(15, timeoutSeconds)
        req.httpBody = body

        let (data, response) = try await session.data(for: req)
        try validateHTTP(response: response, data: data)

        struct ChatResponse: Decodable {
            struct Message: Decodable {
                let content: String?
            }
            let message: Message?
            let response: String?
        }

        let chat = try JSONDecoder().decode(ChatResponse.self, from: data)
        let rawContent = (chat.message?.content ?? chat.response ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawContent.isEmpty else {
            throw OllamaClientError.emptyResponse
        }

        return try Self.parseSuggestionJSON(rawContent)
    }

    public static func parseSuggestionJSON(_ raw: String) throws -> RenameSuggestion {
        // Strip <think>...</think> blocks if any reasoning model emitted them
        var cleaned = raw.replacingOccurrences(
            of: #"<think>[\s\S]*?</think>"#,
            with: "",
            options: .regularExpression
        ).trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip markdown code fences if present
        if cleaned.hasPrefix("```") {
            cleaned = cleaned.replacingOccurrences(of: #"^```(?:json)?\s*"#, with: "", options: .regularExpression)
            cleaned = cleaned.replacingOccurrences(of: #"\s*```$"#, with: "", options: .regularExpression)
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Extract first balanced JSON object if there is surrounding text
        if let firstBrace = cleaned.firstIndex(of: "{"),
           let lastBrace = cleaned.lastIndex(of: "}"),
           firstBrace <= lastBrace {
            cleaned = String(cleaned[firstBrace...lastBrace])
        }

        guard let data = cleaned.data(using: .utf8) else {
            throw OllamaClientError.invalidJSON("Non-UTF8 output")
        }

        do {
            guard let rawObject = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw OllamaClientError.invalidJSON("Expected JSON object — raw: \(cleaned.prefix(200))")
            }

            // Normalize top-level keys case-insensitively (e.g. "Date" vs "date")
            var lowercased: [String: Any] = [:]
            for (k, v) in rawObject {
                lowercased[k.lowercased()] = v
            }

            func stringValue(_ keys: [String]) -> String? {
                for key in keys {
                    if let val = lowercased[key] {
                        if val is NSNull { continue }
                        if let str = val as? String {
                            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmed.isEmpty && trimmed.lowercased() != "null" && trimmed.lowercased() != "none" {
                                return trimmed
                            }
                        }
                    }
                }
                return nil
            }

            guard let title = stringValue(["title", "filename", "name", "suggested_title"]), !title.isEmpty else {
                throw OllamaClientError.invalidJSON("Empty title returned")
            }

            return RenameSuggestion(
                date: stringValue(["date", "document_date", "doc_date"]),
                title: title,
                documentType: stringValue(["document_type", "documenttype", "type"]),
                confidence: stringValue(["confidence"]),
                reasoning: stringValue(["reasoning", "reason", "notes"])
            )
        } catch let error as OllamaClientError {
            throw error
        } catch {
            throw OllamaClientError.invalidJSON("\(error.localizedDescription) — raw: \(cleaned.prefix(200))")
        }
    }

    private func buildEndpoint(baseURL: String, path: String) throws -> URL {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: trimmed + path), url.scheme != nil, url.host != nil else {
            throw OllamaClientError.invalidURL(baseURL)
        }
        return url
    }

    private func validateHTTP(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw OllamaClientError.httpError(http.statusCode, body)
        }
    }
}
