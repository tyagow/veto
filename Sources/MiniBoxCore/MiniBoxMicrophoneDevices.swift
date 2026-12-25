import AVFoundation
import CoreAudio
import Foundation
import IOKit
import os

// MARK: - Which microphone to open

/// One audio device of this Mac, read without opening it.
public struct MiniBoxAudioDevice: Equatable, Sendable {
    public var id: UInt32
    public var isBluetooth: Bool
    public var isBuiltIn: Bool
    /// An aggregate belongs to the app that made it (a call app's own echo cancellation), so MiniBox never opens one.
    public var isAggregate: Bool

    public init(id: UInt32, isBluetooth: Bool = false, isBuiltIn: Bool = false, isAggregate: Bool = false) {
        self.id = id
        self.isBluetooth = isBluetooth
        self.isBuiltIn = isBuiltIn
        self.isAggregate = isAggregate
    }
}

/// Picks a microphone that can be opened without changing the sound of other apps.
///
/// Opening the microphone of a Bluetooth headset switches the headset from music quality to call quality, and closing
/// it switches back. Each switch stops the sound of every app for a moment (measured 2026-12-22: 17, 36 and 1 failed
/// writes of Chrome's audio at the start, start and stop of a recording). So a Bluetooth microphone is only used while
/// another app keeps it open, or when this Mac has no other.
public enum MiniBoxMicrophoneChoice {
    /// `call` are the microphones of the call being recorded, which come first. `inUse` are those other apps have open.
    public static func pick(current: UInt32? = nil, call: [UInt32] = [], inUse: Set<UInt32>, inputs: [MiniBoxAudioDevice],
                            defaultInput: UInt32?) -> UInt32? {
        func isFree(_ device: MiniBoxAudioDevice) -> Bool { !device.isBluetooth || inUse.contains(device.id) }
        let usable = inputs.filter { !$0.isAggregate }
        let call = call.filter { id in usable.contains { $0.id == id } }
        if let current, call.contains(current) { return current }
        if let first = call.first { return first }
        // Stay where we are, unless we alone hold a Bluetooth headset in call quality.
        if let current, let device = usable.first(where: { $0.id == current }), isFree(device) { return current }
        if let device = usable.first(where: { $0.id == defaultInput }), isFree(device) { return device.id }
        return (usable.first { $0.isBuiltIn } ?? usable.first { isFree($0) } ?? usable.first)?.id
    }
}

// MARK: - Reading the devices (no permission needed)

public enum MiniBoxAudioReader {
    public static func value<T>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> T? {
        var address = address(selector)
        var size = UInt32(MemoryLayout<T>.size)
        let pointer = UnsafeMutableRawPointer.allocate(byteCount: MemoryLayout<T>.size, alignment: MemoryLayout<T>.alignment)
        defer { pointer.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, pointer) == noErr else { return nil }
        return pointer.load(as: T.self)
    }

    public static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector)
        var size = UInt32(MemoryLayout<CFString?>.size)
        var result: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &result) == noErr, let result else { return nil }
        return result.takeRetainedValue() as String
    }

    public static func list(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                            scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var address = address(selector, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// The devices that record (`kAudioObjectPropertyScopeInput`) or play (`…Output`).
    public static func devices(scope: AudioObjectPropertyScope) -> [MiniBoxAudioDevice] {
        let devices = list(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices).filter {
            !list($0, kAudioDevicePropertyStreams, scope: scope).isEmpty
        }.map { id in
            let transport: UInt32 = value(id, kAudioDevicePropertyTransportType) ?? 0
            return MiniBoxAudioDevice(id: id,
                                      isBluetooth: transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE,
                                      isBuiltIn: transport == kAudioDeviceTransportTypeBuiltIn,
                                      isAggregate: transport == kAudioDeviceTransportTypeAggregate || transport == kAudioDeviceTransportTypeAutoAggregate)
        }
        guard scope == kAudioObjectPropertyScopeInput, isLidClosed() else { return devices }
        return withLidClosed(devices)
    }

    /// A closed lid turns off the Mac's own microphone: it would only give silence, so any other one is better.
    static func withLidClosed(_ inputs: [MiniBoxAudioDevice]) -> [MiniBoxAudioDevice] {
        let others = inputs.filter { !$0.isBuiltIn }
        return others.contains { !$0.isAggregate } ? others : inputs
    }

    public static func defaultDevice(_ selector: AudioObjectPropertySelector) -> UInt32? {
        let id: AudioObjectID? = value(AudioObjectID(kAudioObjectSystemObject), selector)
        return id == kAudioObjectUnknown ? nil : id
    }

    /// The format of the first microphone stream of a device, as CoreAudio hands it to an app.
    public static func inputFormat(_ device: AudioObjectID) -> AudioStreamBasicDescription? {
        list(device, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput).first
            .flatMap { value($0, kAudioStreamPropertyVirtualFormat) }
    }

    /// The CoreAudio object of every process that uses sound.
    public static func processes() -> [AudioObjectID] { list(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList) }

    /// The microphones that apps other than MiniBox and Veto have open now.
    public static func inputsInUse() -> Set<UInt32> {
        let own = ProcessInfo.processInfo.processIdentifier
        return processes().reduce(into: []) { found, process in
            let running: UInt32 = value(process, kAudioProcessPropertyIsRunningInput) ?? 0, pid: pid_t = value(process, kAudioProcessPropertyPID) ?? 0
            guard running != 0, pid != own, !isOurs(string(process, kAudioProcessPropertyBundleID) ?? "") else { return }
            found.formUnion(list(process, kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeInput))
        }
    }

    /// MiniBox and Veto must not keep a headset in call quality for each other.
    public static func isOurs(_ bundleID: String) -> Bool {
        // The same as in `MiniBoxAppLink`, which belongs to the main actor.
        ["com.tiago.minibox", "com.tiago.apresentacao"].contains { (own: String) -> Bool in bundleID == own || bundleID.hasPrefix(own + ".") }
    }

    private static func isLidClosed() -> Bool {
        let power = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard power != 0 else { return false }
        defer { IOObjectRelease(power) }
        return IORegistryEntryCreateCFProperty(power, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool ?? false
    }
}

// MARK: - The real speed of the audio

/// Measures how many samples a second a device really delivers.
///
/// A tap says 48 000 while its buffers come at the speed of the output device: 16 000 with a headset in a call,
/// 44 100 with Bluetooth music. Trusting the label made "Outros" play 3 times too fast.
public struct MiniBoxRateMeter: Sendable {
    public private(set) var rate: Double
    private var windowStart: Double?
    private var last: Double = 0
    private var frames: Double = 0
    static let known: [Double] = [8_000, 11_025, 12_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000, 88_200, 96_000, 176_400, 192_000]
    static let window = 1.0

    public init(rate: Double) { self.rate = rate }

    /// `time` is when the buffer's first sample was taken, in seconds. Returns the rate to read this buffer with.
    public mutating func add(frames count: Int, at time: Double) -> Double {
        guard count > 0 else { return rate }
        // A hole in the audio says nothing about its speed: start measuring again.
        if let start = windowStart, time > last, time - last < 0.25 {
            let elapsed = time - start
            if elapsed >= Self.window {
                let measured = frames / elapsed
                if let match = Self.known.min(by: { abs($0 - measured) < abs($1 - measured) }), abs(match - measured) / match < 0.02 { rate = match }
                windowStart = time
                frames = 0
            }
        } else {
            windowStart = time
            frames = 0
        }
        last = time
        frames += Double(count)
        return rate
    }
}

// MARK: - One open device

public struct MiniBoxAudioError: LocalizedError, Equatable, Sendable {
    public var status: OSStatus
    public var errorDescription: String? { L("erro \(status)") }
}

/// A device MiniBox reads now.
public protocol MiniBoxOpenDevice: AnyObject {
    /// The microphone, or the output whose clock the call audio follows.
    var device: UInt32 { get }
    /// When the last audio arrived.
    var heard: Date? { get }
    func close()
}

/// Turns the raw buffers of a device into PCM at their real speed. Runs only on the device's own queue.
public final class MiniBoxDeviceTake: @unchecked Sendable {
    /// Which buffer of the list to read: the microphone's is the first; a tap comes after its device's own streams.
    public enum Stream { case first, last }

    private let stream: Stream
    private var description: AudioStreamBasicDescription
    private var format: AVAudioFormat
    private var meter: MiniBoxRateMeter
    private let sink: @Sendable (AVAudioPCMBuffer) -> Void
    private let lock = NSLock()
    private var lastArrival: Date?

    public init?(description: AudioStreamBasicDescription, stream: Stream, sink: @escaping @Sendable (AVAudioPCMBuffer) -> Void) {
        guard description.mSampleRate > 0, description.mChannelsPerFrame > 0, let format = Self.format(description) else { return nil }
        self.description = description
        self.format = format
        self.stream = stream
        self.sink = sink
        meter = MiniBoxRateMeter(rate: description.mSampleRate)
    }

    /// When the last audio arrived. Read from the main thread.
    public var heard: Date? { lock.withLock { lastArrival } }

    public func take(_ list: UnsafePointer<AudioBufferList>, at seconds: Double, now: Date = Date()) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        let bytes = Int(description.mBytesPerFrame)
        guard bytes > 0, let first = buffers.first else { return }
        // Separate channels arrive as one buffer each and need the whole list; packed ones are a single buffer.
        let packed = description.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        let picked = packed && stream == .last ? buffers[buffers.count - 1] : first
        let frames = Int(picked.mDataByteSize) / bytes
        guard frames > 0 else { return }
        lock.withLock { lastArrival = now }
        let rate = meter.add(frames: frames, at: seconds)
        if rate != format.sampleRate {
            description.mSampleRate = rate
            if let changed = Self.format(description) { format = changed }
        }
        guard packed else { return hand(list) }
        // The list must outlive the call to the sink, which copies the audio before it returns.
        withUnsafePointer(to: AudioBufferList(mNumberBuffers: 1, mBuffers: picked)) { hand($0) }
    }

    private func hand(_ list: UnsafePointer<AudioBufferList>) {
        if let buffer = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: list, deallocator: nil).flatMap(Self.usable) { sink(buffer) }
    }

    /// More than 2 channels is an audio interface: the voice is on its first input.
    private static func usable(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard buffer.format.channelCount > 2 else { return buffer }
        return AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: buffer.format.sampleRate, channels: 1, interleaved: false)
            .flatMap { MiniBoxLiveSpeaker.firstChannel(buffer, $0) }
    }

    static func format(_ description: AudioStreamBasicDescription) -> AVAudioFormat? {
        var description = description
        guard description.mChannelsPerFrame > 2 else { return AVAudioFormat(streamDescription: &description) }
        return AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | description.mChannelsPerFrame)
            .flatMap { AVAudioFormat(streamDescription: &description, channelLayout: $0) }
    }
}

/// Reads one device directly. AVAudioEngine is not used for these: it also opens the default output, and with a
/// Bluetooth headset it takes the headset's microphone whatever the call app uses.
public final class MiniBoxDeviceIO: MiniBoxOpenDevice {
    public let device: AudioObjectID
    private let take: MiniBoxDeviceTake
    public var heard: Date? { take.heard }
    private var proc: AudioDeviceIOProcID?

    public init(device: AudioObjectID, take: MiniBoxDeviceTake, queue: DispatchQueue) throws {
        self.device = device
        self.take = take
        var status = AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue) { now, input, time, _, _ in
            let stamp = time.pointee.mFlags.contains(.hostTimeValid) ? time.pointee.mHostTime : now.pointee.mHostTime
            take.take(input, at: Double(AudioConvertHostTimeToNanos(stamp)) / 1_000_000_000)
        }
        guard status == noErr, let proc else { throw MiniBoxAudioError(status: status) }
        status = AudioDeviceStart(device, proc)
        guard status == noErr else {
            close()
            throw MiniBoxAudioError(status: status)
        }
    }

    public func close() {
        guard let proc else { return }
        AudioDeviceStop(device, proc)
        AudioDeviceDestroyIOProcID(device, proc)
        self.proc = nil
    }

    deinit { close() }
}

// MARK: - The microphone of dictation

/// What `MiniBoxDeviceMicrophone` asks of CoreAudio. Tests give invented devices, so nothing is opened.
struct MiniBoxMicrophoneHardware: Sendable {
    var inputs: @Sendable () -> [MiniBoxAudioDevice] = { MiniBoxAudioReader.devices(scope: kAudioObjectPropertyScopeInput) }
    var defaultInput: @Sendable () -> UInt32? = { MiniBoxAudioReader.defaultDevice(kAudioHardwarePropertyDefaultInputDevice) }
    var inUse: @Sendable () -> Set<UInt32> = { MiniBoxAudioReader.inputsInUse() }
    var rate: @Sendable (UInt32) -> Double? = { MiniBoxAudioReader.inputFormat($0)?.mSampleRate }
    var open: @Sendable (UInt32, DispatchQueue, @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws -> any MiniBoxOpenDevice = { device, queue, sink in
        guard let format = MiniBoxAudioReader.inputFormat(device),
              let take = MiniBoxDeviceTake(description: format, stream: .first, sink: sink) else { throw MiniBoxListener.Problem.noMicrophone }
        return try MiniBoxDeviceIO(device: device, take: take, queue: queue)
    }
    /// Seconds between two looks at who uses the headset. Nil in tests, which look by hand.
    var looksEvery: Double? = 1
}

/// One microphone read directly, for when the default one is a Bluetooth headset. It leaves the headset within a second
/// of the last other app that used it, and the sound it gives keeps the same format after that.
final class MiniBoxDeviceMicrophone: MiniBoxSound, @unchecked Sendable {
    let format: AVAudioFormat
    private let hardware: MiniBoxMicrophoneHardware
    private let first: UInt32
    private let queue = DispatchQueue(label: "minibox.microphone", qos: .userInitiated)
    /// Not the audio queue: stopping a device waits for its last audio, which could never be delivered there.
    private let looks = DispatchQueue(label: "minibox.microphone.looks", qos: .userInitiated)
    private struct Open {
        var device: (any MiniBoxOpenDevice)?
        var timer: DispatchSourceTimer?
        var take: (@Sendable (AVAudioPCMBuffer) -> Void)?
        var ended: (@Sendable () -> Void)?
    }
    private let open = OSAllocatedUnfairLock(uncheckedState: Open())
    private let loud = OSAllocatedUnfairLock(initialState: 0.0)

    /// Nil when the default microphone is not Bluetooth: AVAudioEngine opens that one, as always.
    init?(_ hardware: MiniBoxMicrophoneHardware = .init()) throws {
        let inputs = hardware.inputs(), usual = hardware.defaultInput()
        guard inputs.contains(where: { $0.id == usual && $0.isBluetooth }),
              let device = MiniBoxMicrophoneChoice.pick(inUse: hardware.inUse(), inputs: inputs, defaultInput: usual) else { return nil }
        // Falling back to AVAudioEngine here would open the headset.
        guard let rate = hardware.rate(device), rate > 0, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else {
            throw MiniBoxListener.Problem.noMicrophone
        }
        self.hardware = hardware
        self.format = format
        first = device
    }

    var level: Double { loud.withLock { $0 } }

    func start(_ take: @escaping @Sendable (AVAudioPCMBuffer) -> Void, ended: @escaping @Sendable () -> Void) throws {
        open.withLockUnchecked { $0.take = take; $0.ended = ended }
        do { try read(first) } catch { close(); throw MiniBoxListener.Problem.noMicrophone }
        guard let seconds = hardware.looksEvery else { return }
        let timer = DispatchSource.makeTimerSource(queue: looks)
        timer.schedule(deadline: .now() + seconds, repeating: seconds)
        timer.setEventHandler { [weak self] in self?.look() }
        open.withLockUnchecked { $0.timer = timer }
        timer.resume()
    }

    /// Who uses the headset now? Moves away from it when only MiniBox does, and says when the microphone is gone.
    func look() {
        guard let current = open.withLockUnchecked({ $0.device?.device }) else { return }
        let inputs = hardware.inputs()
        let next = inputs.contains { $0.id == current }
            ? MiniBoxMicrophoneChoice.pick(current: current, inUse: hardware.inUse(), inputs: inputs, defaultInput: hardware.defaultInput()) : nil
        if next == current { return }
        // Taken out first, so a `close` at the same moment cannot close it a second time.
        open.withLockUnchecked { now in defer { now.device = nil }; return now.device }?.close()
        do {
            guard let next else { throw MiniBoxListener.Problem.noMicrophone }
            try read(next)
        } catch {
            let ended = open.withLockUnchecked { $0.ended }
            close()
            ended?()
        }
    }

    private func read(_ device: UInt32) throws {
        guard let take = open.withLockUnchecked({ $0.take }) else { return }
        let format = format, loud = loud
        let converters = OSAllocatedUnfairLock<(AVAudioFormat, MiniBoxSoundConverter)?>(uncheckedState: nil)
        let made = try hardware.open(device, queue) { buffer in
            // The memory belongs to CoreAudio, so what goes on is always a copy.
            nonisolated(unsafe) let buffer = buffer
            let ready = converters.withLockUnchecked { known in
                if known?.0 != buffer.format { known = MiniBoxSoundConverter(from: buffer.format, to: format).map { (buffer.format, $0) } }
                return known?.1.convert(buffer)
            }
            guard let ready else { return }
            let now = Self.level(of: ready)
            loud.withLock { $0 = now }
            take(ready)
        }
        // Closed while it was opening: let go of it again.
        let isWanted = open.withLockUnchecked { now in
            if now.take != nil { now.device = made }
            return now.take != nil
        }
        if !isWanted { made.close() }
    }

    func close() {
        let old = open.withLockUnchecked { now in defer { now = Open() }; return now }
        old.timer?.cancel()
        old.device?.close()
    }
}
