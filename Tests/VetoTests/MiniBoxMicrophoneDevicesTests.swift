import AVFoundation
import Foundation
import os
import Testing
@testable import MiniBoxCore

/// Dictation never switches a Bluetooth headset to call quality by itself. Invented devices only: nothing is opened.
@Suite("Ditado: não mexe no som do fone Bluetooth")
struct MiniBoxMicrophoneDevicesTests {
    private static let headset = MiniBoxAudioDevice(id: 117, isBluetooth: true), builtIn = MiniBoxAudioDevice(id: 78, isBuiltIn: true)
    private static let virtual = MiniBoxAudioDevice(id: 83), usb = MiniBoxAudioDevice(id: 90)

    private final class Opened: MiniBoxOpenDevice, @unchecked Sendable {
        let device: UInt32
        let sink: @Sendable (AVAudioPCMBuffer) -> Void
        var heard: Date?
        var closes = 0
        init(_ device: UInt32, _ sink: @escaping @Sendable (AVAudioPCMBuffer) -> Void) { self.device = device; self.sink = sink }
        func close() { closes += 1 }
    }

    /// A Mac with invented microphones. Every test uses it from one thread.
    private final class Desk: @unchecked Sendable {
        var inputs: [MiniBoxAudioDevice]
        var usual: UInt32?
        var inUse: Set<UInt32> = []
        var rates: [UInt32: Double] = [117: 16_000, 78: 48_000, 83: 48_000, 90: 44_100]
        var broken: Set<UInt32> = []
        var opened: [Opened] = []
        var heard: [AVAudioPCMBuffer] = []
        var ends = 0

        init(_ inputs: [MiniBoxAudioDevice], usual: UInt32) { self.inputs = inputs; self.usual = usual }

        var openNow: [UInt32] { opened.filter { $0.closes == 0 }.map(\.device) }

        var hardware: MiniBoxMicrophoneHardware {
            MiniBoxMicrophoneHardware(inputs: { self.inputs }, defaultInput: { self.usual }, inUse: { self.inUse }, rate: { self.rates[$0] },
                                      open: { device, _, sink in
                                          if self.broken.contains(device) { throw MiniBoxAudioError(status: -1) }
                                          let made = Opened(device, sink)
                                          self.opened.append(made)
                                          return made
                                      }, looksEvery: nil)
        }

        func start() throws -> MiniBoxDeviceMicrophone? {
            let microphone = try MiniBoxDeviceMicrophone(hardware)
            try microphone?.start({ buffer in self.heard.append(buffer) }, ended: { self.ends += 1 })
            return microphone
        }

        /// A tenth of a second of sound from what is open now, in the format of that device.
        func speak() throws {
            let device = try #require(opened.last { $0.closes == 0 })
            let rate = try #require(rates[device.device])
            let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: true))
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate / 10)))
            buffer.frameLength = buffer.frameCapacity
            let samples = try #require(buffer.floatChannelData?[0])
            for index in 0..<Int(buffer.frameLength) * 2 { samples[index] = 0.5 }
            device.sink(buffer)
        }
    }

    @Test("With an idle headset as the default, the Mac's own microphone is read and the headset is never opened")
    func idleHeadset() throws {
        let desk = Desk([Self.headset, Self.virtual, Self.builtIn], usual: 117)
        let microphone = try #require(try desk.start())
        for _ in 0..<30 { microphone.look() }
        #expect(desk.opened.map(\.device) == [78])
        microphone.close()
        #expect(desk.openNow.isEmpty)
        #expect(desk.ends == 0)
    }

    @Test("Without a Bluetooth default, AVAudioEngine opens the microphone as before")
    func noBluetooth() throws {
        for (inputs, usual) in [([Self.builtIn], 78), ([Self.usb, Self.builtIn], 90), ([Self.headset, Self.builtIn], 78), ([], 0)] as [([MiniBoxAudioDevice], UInt32)] {
            let desk = Desk(inputs, usual: usual)
            let microphone = try desk.start()
            #expect(microphone == nil)
            #expect(desk.opened.isEmpty)
        }
    }

    @Test("A headset another app has open is used, and left at the first look after that app lets it go")
    func callEnds() throws {
        let desk = Desk([Self.headset, Self.builtIn], usual: 117)
        desk.inUse = [117]
        let microphone = try #require(try desk.start())
        microphone.look()
        #expect(desk.openNow == [117])
        for _ in 0..<10 { try desk.speak() }
        desk.inUse = []
        microphone.look()
        #expect(desk.openNow == [78])
        for _ in 0..<10 { try desk.speak() }
        // It does not go back when the next call starts: every change is a risk for the sound.
        desk.inUse = [117]
        for _ in 0..<30 { microphone.look() }
        #expect(desk.opened.map(\.device) == [117, 78])
        // The speech engine was told one format and keeps getting it, at the right length.
        #expect(!desk.heard.contains { $0.format != microphone.format })
        #expect(microphone.format.sampleRate == 16_000 && microphone.format.channelCount == 1)
        let lengths = desk.heard.map { Int($0.frameLength) }
        print("DICTATION_LENGTH \(lengths.reduce(0, +)) of 32000 samples, buffers \(lengths.suffix(10))")
        #expect(abs(lengths.reduce(0, +) - 32_000) < 160)
        #expect(microphone.level > 0.5)
        #expect(desk.ends == 0)
    }

    @Test("A headset that is the only microphone is used and kept")
    func onlyHeadset() throws {
        let desk = Desk([Self.headset, MiniBoxAudioDevice(id: 92, isAggregate: true)], usual: 117)
        let microphone = try #require(try desk.start())
        for _ in 0..<30 { microphone.look() }
        #expect(desk.opened.map(\.device) == [117])
        #expect(desk.openNow == [117])
    }

    @Test("With the lid closed the Mac's own microphone only counts when there is no other")
    func lidClosed() {
        #expect(MiniBoxAudioReader.withLidClosed([Self.headset, Self.builtIn]) == [Self.headset])
        #expect(MiniBoxAudioReader.withLidClosed([Self.usb, Self.builtIn]) == [Self.usb])
        #expect(MiniBoxAudioReader.withLidClosed([Self.builtIn]) == [Self.builtIn])
        let group = MiniBoxAudioDevice(id: 92, isAggregate: true)
        #expect(MiniBoxAudioReader.withLidClosed([Self.builtIn, group]) == [Self.builtIn, group])
    }

    @Test("A microphone that goes away ends the listening once, and so does a failed change")
    func gone() throws {
        let away = Desk([Self.headset, Self.builtIn], usual: 117)
        let first = try #require(try away.start())
        away.inputs = [Self.headset]
        for _ in 0..<5 { first.look() }
        #expect(away.ends == 1)
        #expect(away.opened.map(\.closes) == [1])

        let failing = Desk([Self.headset, Self.builtIn], usual: 117)
        failing.inUse = [117]
        let second = try #require(try failing.start())
        failing.inUse = []
        failing.broken = [78]
        for _ in 0..<5 { second.look() }
        second.close()
        #expect(failing.ends == 1)
        #expect(failing.opened.map(\.closes) == [1])
    }

    @Test("When the other microphone cannot be opened, dictation says so and does not take the headset")
    func cannotOpen() {
        let broken = Desk([Self.headset, Self.builtIn], usual: 117)
        broken.broken = [78]
        #expect(throws: MiniBoxListener.Problem.noMicrophone) { _ = try broken.start() }
        #expect(broken.opened.isEmpty)
        let mute = Desk([Self.headset, Self.builtIn], usual: 117)
        mute.rates = [:]
        #expect(throws: MiniBoxListener.Problem.noMicrophone) { _ = try mute.start() }
        #expect(mute.opened.isEmpty)
    }

    @Test("MiniBox and Veto do not count as another app") @MainActor
    func ours() {
        #expect(MiniBoxAudioReader.isOurs(MiniBoxAppLink.miniBox.bundleID))
        #expect(MiniBoxAudioReader.isOurs(MiniBoxAppLink.veto.bundleID))
        #expect(!MiniBoxAudioReader.isOurs("com.google.Chrome"))
        #expect(!MiniBoxAudioReader.isOurs("com.tiago.miniboxer"))
        #expect(!MiniBoxAudioReader.isOurs(""))
    }
}
