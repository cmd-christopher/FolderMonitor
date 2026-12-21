import Foundation
import Testing
@testable import FolderMonitorCore

@Suite("OllamaClient Parsing Tests")
struct OllamaClientTests {
    @Test("Parses clean JSON suggestion")
    func parseCleanJSON() throws {
        let raw = """
        {"date":"2026-11-15","title":"State Farm Auto Policy","document_type":"Policy","confidence":"high","reasoning":"Header shows State Farm policy issued Nov 15, 2026."}
        """
        let result = try OllamaClient.parseSuggestionJSON(raw)
        #expect(result.date == "2026-11-15")
        #expect(result.title == "State Farm Auto Policy")
        #expect(result.documentType == "Policy")
    }

    @Test("Strips think blocks and markdown code fences")
    func parseFencedAndThinkOutput() throws {
        let raw = """
        <think>
        Let me examine the invoice header... date is 2026-10-01.
        </think>
        ```json
        {
          "date": "2026-10-01",
          "title": "Quest Diagnostics Lab Results",
          "document_type": "Medical Record",
          "confidence": "high",
          "reasoning": "Lab report header"
        }
        ```
        """
        let result = try OllamaClient.parseSuggestionJSON(raw)
        #expect(result.date == "2026-10-01")
        #expect(result.title == "Quest Diagnostics Lab Results")
    }

    @Test("Handles capitalized keys and string nulls from local MLX models")
    func parseCapitalizedKeys() throws {
        let raw = """
        {"Date": "2026-11-15", "Title": "State Farm Automobile Insurance Renewal", "Document_Type": "Insurance Policy", "Confidence": "high", "Reasoning": "Effective date shown."}
        """
        let result = try OllamaClient.parseSuggestionJSON(raw)
        #expect(result.date == "2026-11-15")
        #expect(result.title == "State Farm Automobile Insurance Renewal")
        #expect(result.documentType == "Insurance Policy")

        let nullDateRaw = #"{"Date": "null", "Title": "Undated Handout"}"#
        let nullDate = try OllamaClient.parseSuggestionJSON(nullDateRaw)
        #expect(nullDate.date == nil)
        #expect(nullDate.title == "Undated Handout")
    }

    @Test("Rejects empty title")
    func rejectEmptyTitle() {
        let raw = #"{"date": null, "title": "   "}"#
        #expect(throws: OllamaClientError.self) {
            _ = try OllamaClient.parseSuggestionJSON(raw)
        }
    }
}
