import Foundation
@testable import MiniBoxCore
import Testing

/// A public update must never replace a build made on this Mac, and must wait while the microphone is in use.
@Suite("Updater auto-install gate")
struct UpdaterAutoInstallGateTests {
    @Test("A build installed on this Mac is never replaced silently")
    func keepsLocalBuild() {
        #expect(MiniBoxAutoInstallGate.decide(isLocalBuild: true, microphoneInUse: false) == .keepLocalBuild)
        #expect(MiniBoxAutoInstallGate.decide(isLocalBuild: true, microphoneInUse: true) == .keepLocalBuild)
    }

    @Test("The public build waits while a call or recording uses the microphone")
    func waitsForMicrophone() {
        #expect(MiniBoxAutoInstallGate.decide(isLocalBuild: false, microphoneInUse: true) == .waitForMicrophone)
        #expect(MiniBoxAutoInstallGate.decide(isLocalBuild: false, microphoneInUse: false) == .install)
    }

    @Test("The local-build marker is read from Info.plist")
    func readsLocalBuildMarker() {
        #expect(MiniBoxUpdater.isLocalBuild(infoDictionary: ["MiniBoxLocalBuild": true]))
        #expect(!MiniBoxUpdater.isLocalBuild(infoDictionary: ["MiniBoxLocalBuild": false]))
        #expect(!MiniBoxUpdater.isLocalBuild(infoDictionary: ["CFBundleVersion": "575"]))
        #expect(!MiniBoxUpdater.isLocalBuild(infoDictionary: nil))
    }

    @Test("Krisp relays the microphone and does not count as a call")
    func krispIsRelay() {
        #expect(MiniBoxMicrophoneActivity.isRelay("ai.krisp.krispMac"))
        #expect(!MiniBoxMicrophoneActivity.isRelay("com.google.Chrome.helper"))
        #expect(!MiniBoxMicrophoneActivity.isRelay("com.example.app"))
    }

}
