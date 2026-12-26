import AppKit
import Foundation
import os
import Testing
@testable import MiniBoxCore
@testable import MiniBoxPresentation
@testable import PrismTool

/// The addresses end in `.invalid`: a picture that is refused never gets as far as the network.
@Suite("A picture that shows a password stays on the machines of the person", .serialized)
struct PictureGuardTests {
    private static let cloud = MiniBoxAIProfile(backend: .openAICompatible, model: "nuvem", endpointURL: "https://nuvem.invalid/v1")

    @MainActor private static func picture(_ words: String) throws -> Data {
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 900, pixelsHigh: 200, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 900, height: 200).fill()
        (words as NSString).draw(at: NSPoint(x: 30, y: 80), withAttributes: [.font: NSFont.systemFont(ofSize: 40), .foregroundColor: NSColor.black])
        return try #require(rep.representation(using: .jpeg, properties: [:]))
    }

    @MainActor private static func isKept(_ work: @MainActor () async throws -> Void) async -> Bool {
        do { try await work(); return false } catch { if case MiniBoxAIRunnerError.localFailed(MiniBoxPictureGuard.kept) = error { return true }; return false }
    }

    @Test("The words in the picture decide, and so do the words beside it")
    @MainActor func decides() async throws {
        let secret = try Self.picture("The password is hunter2"), plain = try Self.picture("O almoço é ao meio-dia")
        #expect(await MiniBoxPictureGuard.words(in: secret).contains("hunter2"))
        #expect(await Self.isKept { try await MiniBoxPictureGuard.check([secret], text: "", for: Self.cloud) })
        #expect(await Self.isKept { try await MiniBoxPictureGuard.check([plain, secret], text: "", for: MiniBoxAIProfile(backend: .claudeCLI)) })
        #expect(await Self.isKept { try await MiniBoxPictureGuard.check([plain], text: "a senha é casa1234", for: Self.cloud) })
        #expect(await Self.isKept { try await MiniBoxPictureGuard.check([plain], text: "a [REDACTED]", for: Self.cloud) }, "who asked had already hidden it")
        try await MiniBoxPictureGuard.check([plain], text: "Que horas?", for: Self.cloud)
        try await MiniBoxPictureGuard.check([], text: "a senha é casa1234", for: Self.cloud)
        try await MiniBoxPictureGuard.check([secret], text: "", for: MiniBoxAIProfile(backend: .splashLocal))
    }

    /// Vision used to hold the threads of Swift, and with one picture for each core the whole app stopped.
    @Test("More pictures than cores are read at the same time, and all of them end", .timeLimit(.minutes(5)))
    @MainActor func manyAtOnce() async throws {
        let picture = try Self.picture("The password is hunter2"), count = ProcessInfo.processInfo.activeProcessorCount * 2
        let read = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<count { group.addTask { await MiniBoxPictureGuard.words(in: picture).contains("hunter2") } }
            var found = 0
            for await right in group where right { found += 1 }
            return found
        }
        #expect(read == count)
    }

    @Test("Each way out passes there: the order, one chosen AI, Claude and the Chat")
    @MainActor func everyWayOut() async throws {
        let secret = try Self.picture("Senha do wifi: Tigre#2290")
        #expect(await Self.isKept { _ = try await MiniBoxAIOrder.complete(system: "", user: "Oi", jpeg: secret, readers: [MiniBoxAIReader(name: "Nuvem", profile: Self.cloud)]) })
        #expect(await Self.isKept { _ = try await MiniBoxAIRunner.shared.complete(profile: Self.cloud, systemPrompt: "", userPrompt: "Oi", imageJPEGData: secret) })
        #expect(await Self.isKept { _ = try await MiniBoxCLI.readWithClaude(MiniBoxAIProfile(backend: .claudeCLI), system: "", prompt: "Oi", jpeg: secret, path: "/nada", onPartial: nil) })
        for profile in [Self.cloud, MiniBoxAIProfile(backend: .codexCLI), MiniBoxAIProfile(backend: .piCLI)] {
            #expect(await Self.isKept { _ = try await PrismHarnessRunner().run(tier: .quickSummary, profile: profile, selectedText: "", instruction: "O que é?", imagePNGData: secret, allowFallback: false) }, "\(profile.backend)")
        }
        #expect(PresentationOnline.reason(MiniBoxAIRunnerError.localFailed(MiniBoxPictureGuard.kept)) == MiniBoxPictureGuard.kept)
    }

    @Test("The next AI of the person still sees it, and the one that did not get it is not taken as broken")
    func theNextOne() async throws {
        let cloud = MiniBoxAIReader(id: "cloud", name: "Nuvem", profile: Self.cloud), here = MiniBoxAIReader(id: "here", name: "Este Mac", profile: MiniBoxAIProfile(backend: .splashLocal))
        let health = MiniBoxAIHealth()
        let found = try await MiniBoxAIRelay(readers: [cloud, here], health: health).run(letters: 2, jpeg: Data([1])) { reader, _, _ in
            guard reader.isPrivate else { throw MiniBoxAIRunnerError.localFailed(MiniBoxPictureGuard.kept) }
            return "ok"
        }
        #expect(found.reader.id == "here" && health.isWell(cloud))
    }
}
