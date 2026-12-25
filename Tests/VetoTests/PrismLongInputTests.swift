import Foundation
@testable import MiniBoxPresentation
import PrismTool
import Testing

@Suite("Prism YouTube Transcript, Subtitles & Smart Long-Text Chunking")
struct PrismLongInputTests {
    @Test("YouTube video ID extraction handles watch, short, live, shorts, embed, and rejects non-YouTube URLs")
    func youtubeVideoIDExtraction() {
        #expect(PrismYouTubeTranscriptFetcher.extractVideoID(from: "https://www.youtube.com/watch?v=dQw4w9WgXcQ") == "dQw4w9WgXcQ")
        #expect(PrismYouTubeTranscriptFetcher.extractVideoID(from: "https://youtu.be/dQw4w9WgXcQ?t=120") == "dQw4w9WgXcQ")
        #expect(PrismYouTubeTranscriptFetcher.extractVideoID(from: "https://youtube.com/live/abcDEF123_-?feature=share") == "abcDEF123_-")
        #expect(PrismYouTubeTranscriptFetcher.extractVideoID(from: "https://m.youtube.com/shorts/1234567890a") == "1234567890a")
        #expect(PrismYouTubeTranscriptFetcher.extractVideoID(from: "https://example.com/watch?v=dQw4w9WgXcQ") == nil)
        #expect(PrismYouTubeTranscriptFetcher.extractVideoID(from: "A multi-line paragraph\nwith https://youtu.be/dQw4w9WgXcQ inside") == nil)
    }

    @Test("YouTube JSON3 and XML caption parsers produce clean timestamped paragraphs")
    func youtubeCaptionParsers() {
        let json3 = """
        {
          "events": [
            {"tStartMs": 0, "segs": [{"utf8": "Welcome to the podcast."}]},
            {"tStartMs": 5000, "segs": [{"utf8": "Today we talk about Postgres."}]},
            {"tStartMs": 65000, "segs": [{"utf8": "Minute one deep dive."}]}
          ]
        }
        """
        let parsedJSON = PrismYouTubeTranscriptFetcher.parseJSON3Transcript(data: Data(json3.utf8))
        #expect(parsedJSON?.contains("[00:00]") == true)
        #expect(parsedJSON?.contains("Today we talk about Postgres.") == true)
        #expect(parsedJSON?.contains("[01:05]") == true)

        let xml = """
        <transcript>
          <text start="0.0" dur="3.2">Hello &amp; welcome</text>
          <text start="62.5" dur="4.0">It&amp;#39;s minute one</text>
        </transcript>
        """
        let parsedXML = PrismYouTubeTranscriptFetcher.parseTimedTextXML(xml)
        #expect(parsedXML.contains("[00:00] Hello & welcome"))
        #expect(parsedXML.contains("[01:02] It's minute one"))
        #expect(PrismYouTubeTranscriptFetcher.extractInnertubeAPIKey(from: #"{"INNERTUBE_API_KEY":"fake-key-1"}"#) == "fake-key-1")
    }

    @Test("PrismSubtitleParser cleans SRT & rolling VTT captions and deduplicates repeated lines")
    func subtitleParserCleansVTTAndSRT() {
        let vtt = """
        WEBVTT
        Kind: captions
        Language: en

        00:00:01.000 --> 00:00:03.000
        <c>Welcome everyone</c>

        00:00:03.000 --> 00:00:05.000
        Welcome everyone
        to this episode

        00:01:04.500 --> 00:01:08.000
        Now let's discuss scaling.
        """
        let clean = PrismSubtitleParser.parse(vtt)
        #expect(clean.contains("[00:01] Welcome everyone to this episode"))
        #expect(clean.contains("[01:04] Now let's discuss scaling."))
        #expect(!clean.contains("WEBVTT"))
        #expect(!clean.contains("<c>"))
    }

    @Test("PrismLongTextChunker splits giant documents losslessly and retrieves middle excerpts for follow-up questions")
    func longTextChunkingAndMiddleRetrieval() {
        let intro = "# 3-Hour Systems Engineering Podcast\nHost: Alice & Bob\n\n"
        let fillerA = String(repeating: "General architecture discussion about caching and queues. ", count: 140)
        let middleNeedle = "\n\n[01:14:20] Specifically regarding Postgres vacuum tuning: we lowered autovacuum_naptime to 15 seconds and saw p99 latency drop by 62%.\n\n"
        let fillerB = String(repeating: "Closing remarks on hiring, culture, and team velocity. ", count: 140)
        let hugeDoc = intro + fillerA + middleNeedle + fillerB

        // 1. Chunker preserves full coverage including the middle
        let chunks = PrismLongTextChunker.splitIntoChunks(hugeDoc, targetChunkChars: 4_000)
        #expect(chunks.count >= 3)
        let rejoined = chunks.map(\.text).joined(separator: "\n\n")
        #expect(rejoined.contains("autovacuum_naptime"))

        // 2. Follow-up retriever finds the exact middle section even under tight character budget
        let retrieved = PrismLongTextChunker.relevantContext(
            from: hugeDoc,
            query: "what did they say about Postgres autovacuum tuning?",
            maxCharacters: 5_000
        )
        #expect(retrieved.wasFiltered == true)
        #expect(retrieved.text.contains("3-Hour Systems Engineering Podcast"))
        #expect(retrieved.text.contains("autovacuum_naptime"))
        #expect(retrieved.text.contains("62%"))
    }

    @Test("PrismTickerDistiller parses structured JSON, normalizes priority/channel, and falls back cleanly")
    func tickerDistillerParsingAndFallback() {
        let raw = """
        <think>summarizing</think>
        {
          "headline": "Deploy blocked on Redis migration timeout",
          "details": "- Timeout hit after 90s on staging\\n- Rollback ready",
          "priority": "urgent",
          "channel": "Deploy Alerts"
        }
        """
        let parsed = PrismTickerDistiller.parse(raw: raw, fallbackSource: "source")
        #expect(parsed?.headline == "Deploy blocked on Redis migration timeout")
        #expect(parsed?.priority == "urgent")
        #expect(parsed?.channel == "deploy-alerts")
        #expect(parsed?.details.contains("Rollback ready") == true)

        let fb = PrismTickerDistiller.fallback(from: "Line one headline\nMore details below")
        #expect(fb.headline == "Line one headline")
        #expect(fb.channel == "prism-radar")
        #expect(fb.priority == "normal")
    }

    @Test("PrismSessionStore preserves YouTube titles, records Ticker Stream videos, and supports 1-click category filtering")
    @MainActor
    func sessionFilterAndYouTubePersistence() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-filter-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let defaults = UserDefaults(suiteName: "prism-filter-test-\(UUID().uuidString)") ?? .standard
        let store = PrismSessionStore(rootDirectory: tempDir, defaults: defaults)

        let ytTranscript = """
        # Deep Dive into Local LLMs on Apple Silicon
        Channel: Systems Lab
        URL: https://www.youtube.com/watch?v=dQw4w9WgXcQ

        [00:00] Today we benchmark quantized KV caches across M4 Max machines.
        """

        // 1. Real YouTube video title is preserved even when AI answer starts with meta phrasing
        let derived = PrismSessionRecord.deriveTitle(
            sourceText: ytTranscript,
            firstMarkdown: "Nothing needed from you · just awareness: Benchmarks improved.",
            sourceAppName: "YouTube · Systems Lab",
            hasImage: false
        )
        #expect(derived == "Deep Dive into Local LLMs on Apple Silicon")

        // 2. Ticker Stream (`⌃⇧T`) persists YouTube video into Prism history
        let ytSaved = store.recordTickerStreamSession(
            originalText: ytTranscript,
            sourceAppName: "YouTube · Systems Lab",
            captureMethod: "YouTube Transcript",
            headline: "M4 Max KV cache cuts TTFT by 40%",
            details: "- 4-bit KV cache keeps accuracy intact",
            channel: "ai-infra",
            ttlMinutes: 45
        )
        #expect(ytSaved.title == "Deep Dive into Local LLMs on Apple Silicon")

        // 3. Add a subtitle transcript file and a screenshot session
        let srtRecord = PrismSessionRecord(
            title: "Podcast Episode 42",
            sourceAppName: "episode42.srt",
            captureMethod: "Subtitle File (.srt)",
            sourceText: "[00:01] Hello listeners and welcome back."
        )
        store.saveSession(srtRecord)

        let snapRecord = PrismSessionRecord(
            title: "Architecture Diagram",
            sourceAppName: "SnapShot",
            captureMethod: "SnapShot Vision",
            sourceText: "",
            imageFileName: "snap.png"
        )
        store.saveSession(snapRecord, imagePNGData: Data([0x89, 0x50, 0x4E, 0x47]))

        let noteRecord = PrismSessionRecord(
            title: "Short Slack Note",
            sourceAppName: "Slack",
            captureMethod: "Selection",
            sourceText: "Ship v2.1.7 tonight."
        )
        store.saveSession(noteRecord)

        #expect(store.count(for: .all) == 4)
        #expect(store.count(for: .youtube) == 1)
        #expect(store.count(for: .transcript) == 2)
        #expect(store.count(for: .screenshot) == 1)

        #expect(store.filteredIndex(query: "", filter: .youtube).map(\.id) == [ytSaved.id])
        #expect(Set(store.filteredIndex(query: "", filter: .transcript).map(\.id)) == Set([ytSaved.id, srtRecord.id]))
        #expect(store.filteredIndex(query: "", filter: .screenshot).map(\.id) == [snapRecord.id])
    }
}
