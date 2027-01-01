import Foundation
import Testing
@testable import MiniBoxCore

/// The free voice service drops the line before the first sound now and then. The Listen card asked only one time.
struct DroppedVoiceTests {
    private static let dropped = """
    Traceback (most recent call last):
      File "communicate.py", line 69, in check_response
        raise ConnectionClosedBeforeAudio(
    edge_tts.exceptions.ConnectionClosedBeforeAudio: The service closed the connection before sending any audio (close code 1006).

    """
    private actor Service {
        var answers: [NeuralVoiceSynthesizer.ProcessOutput], asked = 0
        init(_ answers: [(Int32, String)]) { self.answers = answers.map { .init(exitCode: $0.0, stderr: $0.1) } }
        func next() -> NeuralVoiceSynthesizer.ProcessOutput { asked += 1; return answers.removeFirst() }
    }

    /// The answers of the service, how many times it is asked, and how the process ends.
    struct Day: Sendable { var answers: [(Int32, String)], asks: Int, code: Int32 }

    @Test(arguments: [
        Day(answers: [(0, "")], asks: 1, code: 0),
        Day(answers: [(1, dropped), (0, "")], asks: 2, code: 0),
        Day(answers: [(1, dropped), (1, dropped), (0, "")], asks: 3, code: 0),
        Day(answers: [(1, dropped), (1, dropped), (1, dropped), (0, "")], asks: 3, code: 1),
        Day(answers: [(1, "ValueError: Invalid voice"), (0, "")], asks: 1, code: 1),
    ])
    func aDroppedLineIsAskedAgain(_ day: Day) async throws {
        let service = Service(day.answers)
        let result = try await NeuralVoiceSynthesizer.asked(pause: .zero) { await service.next() }
        let asked = await service.asked
        #expect(asked == day.asks && result.exitCode == day.code)
    }

    @Test func thePersonReadsTheSentenceAndNotTheCode() {
        #expect(NeuralVoiceSynthesizer.reason(Self.dropped) == "The service closed the connection before sending any audio (close code 1006).")
        #expect(NeuralVoiceSynthesizer.reason("error: unrecognized arguments: --x\n") == "unrecognized arguments: --x")
        #expect(NeuralVoiceSynthesizer.reason("Could not find it: no file") == "Could not find it: no file")
        #expect(NeuralVoiceSynthesizer.reason(" \n") == nil)
        #expect(NeuralVoiceError.synthesisFailed(NeuralVoiceSynthesizer.reason(Self.dropped) ?? "").wasDropped)
        #expect(!NeuralVoiceError.synthesisFailed("Invalid voice").wasDropped && !NeuralVoiceError.emptyAudio.wasDropped)
    }
}
