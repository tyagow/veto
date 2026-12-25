import CoreAudio
import Foundation

/// Whether any app on this Mac is recording from a microphone right now: a call,
/// a meeting recording, a dictation. Work that would disturb that audio waits.
public enum MiniBoxMicrophoneActivity {
    /// Krisp only relays the microphone for the call app, which is seen on its own.
    static let relayBundleMarkers = ["krisp"]

    public static func isMicrophoneInUse() -> Bool {
        !appsUsingMicrophone().isEmpty
    }

    /// Bundle ids (or "pid N") of the processes with a running audio input.
    public static func appsUsingMicrophone() -> [String] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var processes = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &processes) == noErr else { return [] }
        return processes.compactMap { process in
            guard (uint32(process, kAudioProcessPropertyIsRunningInput) ?? 0) != 0 else { return nil }
            let name = bundleID(process) ?? "pid \(uint32(process, kAudioProcessPropertyPID) ?? 0)"
            return isRelay(name) ? nil : name
        }
    }

    static func isRelay(_ bundleID: String) -> Bool {
        let lowered = bundleID.lowercased()
        return relayBundleMarkers.contains { lowered.contains($0) }
    }

    private static func uint32(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private static func bundleID(_ object: AudioObjectID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyBundleID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var result: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &result) == noErr,
              let value = result?.takeRetainedValue() as String?, !value.isEmpty else { return nil }
        return value
    }
}
