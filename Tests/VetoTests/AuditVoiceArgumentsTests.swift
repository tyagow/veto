import Foundation
import Testing
@testable import MiniBoxCore

/// Every program of the Mac can read the arguments of another one. The text that is read aloud goes by the input.
@Suite struct AuditVoiceArgumentsTests {
    @Test func theTextIsNotAnArgument() {
        let args = NeuralVoiceSynthesizer.edgeArguments(base: ["run"], voiceID: "en-US-AvaMultilingualNeural", mediaPath: "/tmp/a.mp3")
        #expect(args == ["run", "--voice", "en-US-AvaMultilingualNeural", "--file", "/dev/stdin", "--write-media", "/tmp/a.mp3"])
        #expect(!args.contains("--text"))
    }
}
