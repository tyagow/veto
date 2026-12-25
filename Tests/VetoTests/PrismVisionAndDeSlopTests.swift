import CoreGraphics
import Foundation
import MiniBoxCore
@testable import MiniBoxPresentation
import PrismTool
import Testing

@Suite("Prism Vision, Multimodal & De-Slop Tests")
struct PrismVisionAndDeSlopTests {

    // MARK: - PrismDeSlopParser: JSON

    @Test("PrismDeSlopParser parses fenced JSON output and strips think blocks")
    func deSlopParsesFencedJSON() throws {
        let raw = """
        <think>Analyzing dense PRD for decisions, facts, and risks...</think>
        ```json
        {
          "tldr": "Migrate billing worker before Q3 to cut p99 latency by 42%.",
          "decisions": [
            "Approve 2-hour maintenance window on Sunday 02:00 UTC",
            "Choose Stripe webhook replay vs manual backfill"
          ],
          "facts": [
            "p99 latency dropped from 840ms to 485ms in staging",
            "Migration requires 14 GB temporary disk headroom"
          ],
          "risks": [
            "Idempotency keys expire after 24h on legacy retries",
            "No automated rollback if schema v42 partially commits"
          ]
        }
        ```
        """

        let report = try #require(PrismDeSlopParser.parse(raw))
        #expect(report.tldr == "Migrate billing worker before Q3 to cut p99 latency by 42%.")
        #expect(report.decisions.count == 2)
        #expect(report.facts.count == 2)
        #expect(report.risks.count == 2)
        #expect(report.decisions[0].contains("Sunday 02:00 UTC"))
        #expect(report.facts[0].contains("840ms"))
        #expect(report.risks[1].contains("schema v42"))
    }

    @Test("PrismDeSlopParser parses raw JSON with alternate snake_case keys")
    func deSlopParsesRawJSON() throws {
        let raw = """
        {
          "summary": "Keep local Splash model as L1 default.",
          "decisions_needed": ["Enable vision auto-run on SnapShot handoff"],
          "hard_facts": ["TTFT is 180ms on M4 Max"],
          "hidden_risks": ["Large 4K PNGs increase base64 payload size"]
        }
        """

        let report = try #require(PrismDeSlopParser.parse(raw))
        #expect(report.tldr == "Keep local Splash model as L1 default.")
        #expect(report.decisions == ["Enable vision auto-run on SnapShot handoff"])
        #expect(report.facts == ["TTFT is 180ms on M4 Max"])
        #expect(report.risks == ["Large 4K PNGs increase base64 payload size"])
    }

    // MARK: - PrismDeSlopParser: Markdown Headings

    @Test("PrismDeSlopParser parses structured Markdown headings")
    func deSlopParsesMarkdownHeadings() throws {
        let md = """
        **TL;DR:** Switch cache backend to SQLite WAL before shipping v2.

        ## Decisions Needed
        - Sign off on dropping macOS 13 support
        - Confirm 30-day retention default

        ## Hard Facts & Numbers
        1. Cold start drops from 410ms to 95ms
        2. Memory footprint stays under 18 MB

        ## Hidden Risks & Blind Spots
        * WAL checkpoint stalls if disk has < 500 MB free
        """

        let report = try #require(PrismDeSlopParser.parse(md))
        #expect(report.tldr == "Switch cache backend to SQLite WAL before shipping v2.")
        #expect(report.decisions == [
            "Sign off on dropping macOS 13 support",
            "Confirm 30-day retention default"
        ])
        #expect(report.facts == [
            "Cold start drops from 410ms to 95ms",
            "Memory footprint stays under 18 MB"
        ])
        #expect(report.risks == [
            "WAL checkpoint stalls if disk has < 500 MB free"
        ])
    }

    // MARK: - PrismDeSlopParser: Partial & Malformed Inputs

    @Test("PrismDeSlopParser handles partial reports cleanly and rejects malformed/unrelated inputs")
    func deSlopPartialAndMalformedInputs() throws {
        // Partial JSON: only decisions provided
        let partialJSON = """
        {"tldr": "Budget freeze next week.", "decisions": ["Freeze hiring for Q4"]}
        """
        let partial = try #require(PrismDeSlopParser.parse(partialJSON))
        #expect(partial.tldr == "Budget freeze next week.")
        #expect(partial.decisions == ["Freeze hiring for Q4"])
        #expect(partial.facts.isEmpty)
        #expect(partial.risks.isEmpty)

        // Partial Markdown: only risks heading
        let partialMD = """
        ### Hidden Risks
        - Token refresh fails silently offline
        """
        let mdReport = try #require(PrismDeSlopParser.parse(partialMD))
        #expect(mdReport.tldr.isEmpty)
        #expect(mdReport.decisions.isEmpty)
        #expect(mdReport.facts.isEmpty)
        #expect(mdReport.risks == ["Token refresh fails silently offline"])

        // Malformed JSON without fallback headings -> nil
        #expect(PrismDeSlopParser.parse("{ \"decisions\": [broken") == nil)

        // Unrelated JSON object -> nil
        #expect(PrismDeSlopParser.parse("{\"host\": \"127.0.0.1\", \"port\": 8000}") == nil)

        // Standard summary markdown without De-Slop headings -> nil
        let normalSummary = """
        **TL;DR:** Deploy fixed latency.
        - Root cause was connection pool exhaustion.
        - Rollback restored p99 in 15 min.
        """
        #expect(PrismDeSlopParser.parse(normalSummary) == nil)
        #expect(PrismDeSlopParser.parse("") == nil)
    }

    // MARK: - MiniBoxHandoff Image Analysis Wiring

    @Test("PrismMiniApp registers MiniBoxHandoff.shared.onImageForAnalysis and ingests screenshot payloads")
    @MainActor
    func imageHandoffWiring() throws {
        let previousHandler = MiniBoxHandoff.shared.onImageForAnalysis
        defer { MiniBoxHandoff.shared.onImageForAnalysis = previousHandler }

        MiniBoxHandoff.shared.onImageForAnalysis = nil
        #expect(MiniBoxHandoff.shared.canAnalyzeImages == false)

        let app = PrismMiniApp()
        #expect(MiniBoxHandoff.shared.canAnalyzeImages == true)

        let fakePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x01, 0x02])
        let payload = ImageHandoffPayload(
            pngData: fakePNG,
            pixelWidth: 1280,
            pixelHeight: 720,
            sourceName: "SnapShot",
            initialInstruction: "Find the error in this terminal screenshot"
        )

        let delivered = MiniBoxHandoff.shared.sendImageForAnalysis(payload)
        #expect(delivered == true)

        let ingested = try #require(app.lastHandledImage)
        #expect(ingested.hasImage == true)
        #expect(ingested.imagePNGData == fakePNG)
        #expect(ingested.imagePixelSize == CGSize(width: 1280, height: 720))
        #expect(ingested.sourceAppName == "SnapShot")
        #expect(app.lastHandledImageInstruction == "Find the error in this terminal screenshot")

        // Verify backwards-compatible text-only IngestedText defaults
        let textOnly = IngestedText(text: "Hello world", sourceAppName: "Notes", method: "Direct")
        #expect(textOnly.imagePNGData == nil)
        #expect(textOnly.imagePixelSize == nil)
        #expect(textOnly.hasImage == false)
    }

    // MARK: - Multimodal Payload Builder

    @Test("PrismMultimodalPayloadBuilder encodes base64 PNG data URI and OpenAI multimodal content array")
    func multimodalPayloadBuilder() throws {
        let sampleBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0xFF, 0x42])
        let expectedBase64 = sampleBytes.base64EncodedString()
        let expectedURI = "data:image/png;base64,\(expectedBase64)"

        #expect(PrismMultimodalPayloadBuilder.pngDataURI(from: sampleBytes) == expectedURI)

        // Multimodal message with image
        let messages = PrismMultimodalPayloadBuilder.openAIChatMessages(
            system: "You are Prism Vision.",
            user: "Describe the chart",
            imagePNGData: sampleBytes
        )
        #expect(messages.count == 2)
        #expect(messages[0]["role"] as? String == "system")
        #expect(messages[1]["role"] as? String == "user")

        let contentParts = try #require(messages[1]["content"] as? [[String: Any]])
        #expect(contentParts.count == 2)
        #expect(contentParts[0]["type"] as? String == "text")
        #expect(contentParts[0]["text"] as? String == "Describe the chart")
        #expect(contentParts[1]["type"] as? String == "image_url")
        let imageURLObj = try #require(contentParts[1]["image_url"] as? [String: Any])
        #expect(imageURLObj["url"] as? String == expectedURI)

        // Ensure valid JSON serialization
        let serialized = try JSONSerialization.data(withJSONObject: ["messages": messages])
        #expect(!serialized.isEmpty)

        // Text-only message when imagePNGData is nil
        let textOnlyMsg = PrismMultimodalPayloadBuilder.openAIUserMessage(
            text: "Summarize this",
            imagePNGData: nil
        )
        #expect(textOnlyMsg["content"] as? String == "Summarize this")
    }
}
