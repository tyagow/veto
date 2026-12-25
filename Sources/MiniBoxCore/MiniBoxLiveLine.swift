import AVFoundation
import Foundation
import os

/// The line to the service. Tests give one without a network.
public protocol MiniBoxLiveSocket: AnyObject, Sendable {
    func send(_ text: String) async throws
    func receive() async throws -> Data
    func close()
}

/// The service closed the line or never opened it.
public struct MiniBoxLiveBreak: Error, Equatable, Sendable {
    /// The answer of the web server when the line did not open, and the reason when it was closed.
    public var status: Int?, code: Int?, reason: String
    public init(status: Int? = nil, code: Int? = nil, reason: String = "") { self.status = status; self.code = code; self.reason = reason }
}

final class MiniBoxWebSocket: MiniBoxLiveSocket {
    private let task: URLSessionWebSocketTask, session: URLSession

    init(_ request: URLRequest) {
        session = URLSession(configuration: .ephemeral)
        task = session.webSocketTask(with: request)
        // A second of sound in base64 is already 64 KB and a message can have many.
        task.maximumMessageSize = 16 << 20
        task.resume()
    }

    func send(_ text: String) async throws {
        do { try await task.send(.string(text)) } catch { throw broken(error) }
    }

    func receive() async throws -> Data {
        do {
            switch try await task.receive() {
            case .data(let data): return data
            case .string(let text): return Data(text.utf8)
            @unknown default: return Data()
            }
        } catch { throw broken(error) }
    }

    private func broken(_ error: any Error) -> MiniBoxLiveBreak {
        let status = (task.response as? HTTPURLResponse)?.statusCode, code = task.closeCode.rawValue
        return MiniBoxLiveBreak(status: status == 101 ? nil : status, code: code == 0 ? nil : code, reason: task.closeReason.map { String(decoding: $0, as: UTF8.self) } ?? "")
    }

    func close() { task.cancel(with: .normalClosure, reason: nil); session.finishTasksAndInvalidate() }
}

/// The microphone and the speakers of a live talk. Tests give one without sound.
public protocol MiniBoxLiveSound: AnyObject, Sendable {
    var level: Double { get }
    var isPlaying: Bool { get }
    /// Gives 16 bit mono at `rate`. `ended` comes when the device went away.
    func start(rate: Double, _ take: @escaping @Sendable (Data) -> Void, ended: @escaping @Sendable () -> Void) throws
    /// 16 bit mono at 24 kHz, put after what is still playing.
    func play(_ pcm: Data)
    func clear()
    func close()
}

/// One engine for both directions: only so the system can take the voice of the app out of the microphone, and the person
/// can speak over it without headphones.
final class MiniBoxLiveSpeaker: MiniBoxLiveSound, @unchecked Sendable {
    private struct Now { var level = 0.0, left = 0, run = 0 }
    private let engine = AVAudioEngine(), player = AVAudioPlayerNode()
    private let voice = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: MiniBoxLiveService.answerRate, channels: 1, interleaved: false)!
    private let now = OSAllocatedUnfairLock(initialState: Now())
    private let observer = OSAllocatedUnfairLock<NSObjectProtocol?>(uncheckedState: nil)

    var level: Double { now.withLock { $0.level } }
    var isPlaying: Bool { now.withLock { $0.left > 0 } }

    func start(rate: Double, _ take: @escaping @Sendable (Data) -> Void, ended: @escaping @Sendable () -> Void) throws {
        let input = engine.inputNode
        // Before any format is read, because it changes them.
        let cleans = (try? input.setVoiceProcessingEnabled(true)) != nil
        if cleans { input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min) }
        let source = input.outputFormat(forBus: 0)
        guard source.sampleRate > 0, source.channelCount > 0,
              let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: source.sampleRate, channels: 1, interleaved: false),
              let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let converter = MiniBoxSoundConverter(from: mono, to: target) else { throw MiniBoxListener.Problem.noMicrophone }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: voice)
        let now = now
        // The audio thread calls this: nothing here may belong to the main actor.
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(source.sampleRate / 10), format: source) { @Sendable buffer, _ in
            guard let first = Self.firstChannel(buffer, mono) else { return }
            let loud = MiniBoxMicrophone.level(of: first)
            // Without the cleaning it would hear itself, so it is deaf while it speaks.
            let isDeaf = now.withLock { $0.level = loud; return !cleans && $0.left > 0 }
            guard let ready = converter.convert(first) else { return }
            take(isDeaf ? Data(count: Int(ready.frameLength) * 2) : Self.pcm(ready))
        }
        engine.prepare()
        do { try engine.start() } catch { throw MiniBoxListener.Problem.noMicrophone }
        player.play()
        let token = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [engine] _ in if !engine.isRunning { ended() } }
        observer.withLockUnchecked { $0 = token }
    }

    func play(_ pcm: Data) {
        guard engine.isRunning, let buffer = Self.buffer(pcm, voice) else { return }
        let frames = Int(buffer.frameLength), run = now.withLock { $0.left += frames; return $0.run }
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [now] _ in now.withLock { if $0.run == run { $0.left -= frames } } }
    }

    func clear() {
        now.withLock { $0.run += 1; $0.left = 0 }
        player.stop()
        if engine.isRunning { player.play() }
    }

    func close() {
        if let token = observer.withLockUnchecked({ value in defer { value = nil }; return value }) { NotificationCenter.default.removeObserver(token) }
        engine.inputNode.removeTap(onBus: 0)
        player.stop()
        engine.stop()
        now.withLock { $0 = Now(run: $0.run + 1) }
    }

    // MARK: Samples

    /// With the cleaning on, the microphone has many channels and the first one is the voice.
    static func firstChannel(_ buffer: AVAudioPCMBuffer, _ mono: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let from = buffer.floatChannelData, buffer.frameLength > 0, let copy = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength), let to = copy.floatChannelData else { return nil }
        copy.frameLength = buffer.frameLength
        for index in 0..<Int(buffer.frameLength) { to[0][index] = from[0][index * buffer.stride] }
        return copy
    }

    static func pcm(_ buffer: AVAudioPCMBuffer) -> Data {
        guard let samples = buffer.floatChannelData?[0] else { return Data() }
        let whole = (0..<Int(buffer.frameLength)).map { Int16(max(-1, min(1, samples[$0])) * 32_767).littleEndian }
        return whole.withUnsafeBytes { Data($0) }
    }

    static func buffer(_ pcm: Data, _ format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let count = pcm.count / 2
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)), let samples = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(count)
        pcm.withUnsafeBytes { bytes in for index in 0..<count { samples[index] = Float(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: index * 2, as: Int16.self))) / 32_768 } }
        return buffer
    }
}
