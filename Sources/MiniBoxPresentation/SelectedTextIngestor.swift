import AppKit
import os
import ApplicationServices
import Foundation
import MiniBoxCore

public struct IngestedText: Equatable, Sendable {
    public let text: String
    public let sourceAppName: String
    public let method: String
    public let imagePNGData: Data?
    public let imagePixelSize: CGSize?

    public init(
        text: String,
        sourceAppName: String,
        method: String,
        imagePNGData: Data? = nil,
        imagePixelSize: CGSize? = nil
    ) {
        self.text = text
        self.sourceAppName = sourceAppName
        self.method = method
        self.imagePNGData = imagePNGData
        self.imagePixelSize = imagePixelSize
    }

    public var hasImage: Bool {
        if let data = imagePNGData, !data.isEmpty {
            return true
        }
        return false
    }

    public var wordCount: Int {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }

    public var charCount: Int {
        text.count
    }
}

@MainActor
public enum SelectedTextIngestor {
    // Headless unit-test seams; nil in production so live MiniBoxTextBridge runs unconditionally.
    package static var testCaptureSelectedText: (@MainActor () async -> IngestedText?)?
    package static var testCaptureClipboardText: (@MainActor () -> IngestedText?)?
    package static var testCaptureVisibleScreen: (@MainActor () async -> IngestedText?)?
    package static var testCaptureScreen: (@MainActor () async -> IngestedText?)?
    package static var testIsAccessibilityTrusted: (@MainActor () -> Bool)?

    package static var isAccessibilityTrusted: Bool {
        testIsAccessibilityTrusted?() ?? AXIsProcessTrusted()
    }

    /// Captures the currently selected text from the active external application via `MiniBoxTextBridge`.
    public static func captureSelectedText() async -> IngestedText? {
        if let testHook = testCaptureSelectedText {
            return await testHook()
        }
        guard let captured = await MiniBoxTextBridge.captureSelectionOnly(),
              !captured.isEmpty else {
            return nil
        }
        let appName = captured.sourceAppName.trimmingCharacters(in: .whitespacesAndNewlines)
        return IngestedText(
            text: captured.text,
            sourceAppName: appName.isEmpty ? "Active App" : appName,
            method: "Accessibility"
        )
    }

    /// Checks the clipboard type only. Password-manager concealed entries never reach a model.
    package static var clipboardHasText: Bool {
        MiniBoxTextBridge.readSafeClipboardText() != nil
    }

    public static func captureClipboardText() -> IngestedText? {
        if let testHook = testCaptureClipboardText {
            return testHook()
        }
        guard let str = MiniBoxTextBridge.readSafeClipboardText() else {
            return nil
        }
        return IngestedText(text: str, sourceAppName: "Clipboard", method: "Clipboard")
    }

    /// A copied picture, for the presentation. Copied text wins, except for a link that came with its picture.
    package static func captureClipboardPicture() async -> IngestedText? {
        guard testCaptureClipboardText == nil, let picture = await MiniBoxTextBridge.captureClipboardImage() else { return nil }
        return IngestedText(text: picture.text, sourceAppName: picture.sourceAppName, method: "Clipboard",
                            imagePNGData: picture.imagePNGData, imagePixelSize: picture.imagePixelSize)
    }

    /// What a drag brought. The drag takes it away when it ends, so everything is copied at once.
    package struct Dropped {
        private let copy = NSPasteboard.withUniqueName()

        package init(_ pasteboard: NSPasteboard) {
            copy.clearContents()
            copy.writeObjects((pasteboard.pasteboardItems ?? []).map { item in
                let kept = NSPasteboardItem()
                for type in item.types { if let data = item.data(forType: type) { kept.setData(data, forType: type) } }
                return kept
            })
        }

        @MainActor package func read() async -> IngestedText? {
            defer { copy.releaseGlobally() }
            if let picture = await MiniBoxTextBridge.captureClipboardImage(pasteboard: copy) {
                return IngestedText(text: picture.text, sourceAppName: picture.sourceAppName, method: "Clipboard",
                                    imagePNGData: picture.imagePNGData, imagePixelSize: picture.imagePixelSize)
            }
            if let file = SelectedTextIngestor.file(in: copy) { return file }
            guard let text = copy.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            return IngestedText(text: text, sourceAppName: L("Texto solto"), method: "Clipboard")
        }
    }

    private static func file(in pasteboard: NSPasteboard) -> IngestedText? {
        guard let urls = pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL],
              let url = urls.first(where: { $0.isFileURL && PrismDocumentLoader.supportedExtensions.contains($0.pathExtension.lowercased()) }),
              let loaded = try? PrismDocumentLoader.loadIngestedText(from: url), !loaded.text.isEmpty else { return nil }
        return loaded
    }

    /// Copied text, or the text of a copied file.
    package static func captureClipboardTextOrFile() -> IngestedText? {
        if let testHook = testCaptureClipboardText { return testHook() }
        if let file = file(in: .general) { return file }
        return captureClipboardText()
    }

    /// The window under the pointer, for the presentation, or the front one when the pointer rests on a button of the app
    /// itself. Its own words come first: they are exact and whole. A photo is for what does not describe itself, and goes
    /// along when a drawing takes a good part of the window.
    package static func captureScreen(frontWindowFirst: Bool = false) async -> IngestedText? {
        if let testHook = testCaptureScreen { return await testHook() }
        let app = MiniBoxTextBridge.readableApp(frontWindowFirst: frontWindowFirst)
        let exact = if let app { await MiniBoxWindowText.read(app, at: NSEvent.mouseLocation, byPointer: !frontWindowFirst) } else { MiniBoxWindowText.Reading?.none }
        // Only counts: never the words or the name of the app.
        Logger(subsystem: "com.tiago.minibox", category: "presentation").notice("window text \(exact?.text.count ?? 0), beyond \(exact?.goesBeyond ?? false), picture \(exact?.hasPicture ?? false)")
        if let exact, let app, !exact.hasPicture { return IngestedText(text: exact.text, sourceAppName: app.localizedName ?? L("Tela"), method: "Tela") }
        guard let screen = await MiniBoxTextBridge.captureScreenUnderPointer(frontWindowFirst: frontWindowFirst), screen.hasContent else {
            return exact.map { IngestedText(text: $0.text, sourceAppName: app?.localizedName ?? L("Tela"), method: "Tela") }
        }
        return IngestedText(text: exact?.text ?? screen.text, sourceAppName: screen.sourceAppName, method: "Tela",
                            imagePNGData: screen.imagePNGData, imagePixelSize: screen.imagePixelSize)
    }

    /// Captures the visible window of the frontmost external app (screenshot + OCR) for voice or brief fallback.
    public static func captureVisibleScreenContext() async -> IngestedText? {
        if let testHook = testCaptureVisibleScreen {
            return await testHook()
        }
        guard let screen = await MiniBoxTextBridge.captureFrontmostExternalWindow(),
              screen.hasContent else {
            return nil
        }
        return IngestedText(
            text: screen.text,
            sourceAppName: screen.sourceAppName,
            method: "Tela",
            imagePNGData: screen.imagePNGData,
            imagePixelSize: screen.imagePixelSize
        )
    }
}
