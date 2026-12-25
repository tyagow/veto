import AVFoundation
import CoreAudio
import MiniBoxCore

/// Reads a sentence with the Mac's own voice. The text does not leave this Mac, and nothing is said while a microphone
/// is open: the other side of a call would hear it.
@MainActor
package class PresentationVoice: NSObject, AVSpeechSynthesizerDelegate {
    private lazy var synthesizer: AVSpeechSynthesizer = {
        let made = AVSpeechSynthesizer()
        made.delegate = self
        return made
    }()
    private var finished: (() -> Void)?
    private var isUsed = false

    /// False when it stays silent.
    func say(_ text: String, then finished: @escaping () -> Void) -> Bool {
        stop()
        guard !text.isEmpty, !Self.microphoneIsOpen() else { return false }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = SystemVoice.best(forLanguage: InterfaceLanguage.current.speechCode)
        utterance.preUtteranceDelay = 0.3
        self.finished = finished
        isUsed = true
        synthesizer.speak(utterance)
        return true
    }

    func pause() { if isUsed { synthesizer.pauseSpeaking(at: .word) } }
    func goOn() { if isUsed { synthesizer.continueSpeaking() } }

    func stop() {
        finished = nil
        if isUsed, synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
    }

    package nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let said = utterance.speechString
        Task { @MainActor in self.ended(said) }
    }

    private func ended(_ text: String) {
        let next = finished
        finished = nil
        next?()
    }

    package static func microphoneIsOpen() -> Bool {
        var device = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr, device != 0 else { return false }
        var running: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        address.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running) == noErr && running != 0
    }
}
