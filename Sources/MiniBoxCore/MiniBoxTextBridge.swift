import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import OSLog
import ScreenCaptureKit
import Vision
import UniformTypeIdentifiers

/// Snapshot of the frontmost external application's visible window and extracted text.
public struct MiniBoxCapturedScreenContext: Equatable, Sendable {
    public let text: String
    public let sourceAppName: String
    public let windowTitle: String
    public let imagePNGData: Data?
    public let imagePixelSize: CGSize?

    public init(
        text: String,
        sourceAppName: String,
        windowTitle: String = "",
        imagePNGData: Data? = nil,
        imagePixelSize: CGSize? = nil
    ) {
        self.text = text
        self.sourceAppName = sourceAppName
        self.windowTitle = windowTitle
        self.imagePNGData = imagePNGData
        self.imagePixelSize = imagePixelSize
    }

    public var hasContent: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !(imagePNGData?.isEmpty ?? true)
    }
}

/// Captured input for quick cross-app text refinement: remembers where the text came from
/// and whether pasting back into the previous application is safe.
public struct MiniBoxCapturedSelection: Equatable, Sendable {
    public enum Source: String, Equatable, Sendable {
        case selection
        case clipboard
        case empty

        public var badgeLabel: String {
            switch self {
            case .selection: return L("Da seleção")
            case .clipboard: return L("Do clipboard")
            case .empty: return L("Texto livre")
            }
        }
    }

    public let text: String
    public let source: Source
    public let sourceAppName: String
    public let sourceAppPID: pid_t?
    public let canPasteBack: Bool

    public init(
        text: String,
        source: Source,
        sourceAppName: String,
        sourceAppPID: pid_t? = nil,
        canPasteBack: Bool = false
    ) {
        self.text = text
        self.source = source
        self.sourceAppName = sourceAppName
        self.sourceAppPID = sourceAppPID
        self.canPasteBack = canPasteBack
    }

    public var wordCount: Int {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }

    public var isEmpty: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var sourceSummary: String {
        switch source {
        case .selection:
            return sourceAppName.isEmpty ? L("Da seleção") : L("Da seleção · \(sourceAppName)")
        case .clipboard:
            return L("Do clipboard")
        case .empty:
            return sourceAppName.isEmpty ? L("Texto livre") : L("Texto livre · \(sourceAppName)")
        }
    }
}

/// Shared macOS text capture + safe paste-back bridge in `MiniBoxCore` (R02 pure).
/// Captures selected text via Accessibility first (zero clipboard side effects), falls back to
/// a clipboard-preserving synthetic `⌘C`, then falls back to clipboard text while strictly
/// ignoring password-manager concealed entries (`org.nspasteboard.ConcealedType`).
@MainActor
public enum MiniBoxTextBridge {
    private static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    private static let secretBundlePrefixes = [
        "com.1password",
        "com.agilebits",
        "com.apple.keychainaccess",
        "com.apple.passwords",
        "com.bitwarden",
    ]
    private static let editableRoles: Set<String> = [
        "AXTextArea",
        "AXTextField",
        "AXComboBox",
        "AXSearchField",
        "AXWebArea",
    ]
    private static var rememberedExternalPID: pid_t?
    private static var rememberedExternalAppName: String = ""

    static var isRunningUnderTests: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["XCTestConfigurationFilePath"] != nil
            || env["SWIFT_TESTING_ENABLED"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    /// Snapshots the currently frontmost external application before a MiniBox HUD (like `⌥⇧Space`) takes focus.
    public static func rememberFrontmostExternalApp() {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ownPID else {
            return
        }
        rememberedExternalPID = front.processIdentifier
        rememberedExternalAppName = front.localizedName ?? ""
    }

    /// Resolves the active external application visible on the current desktop/Space
    /// (ignoring MiniBox itself and password managers).
    public static func resolveExternalApplication() -> NSRunningApplication? {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ownPID,
           !isSecretApp(front),
           hasOnScreenWindow(pid: front.processIdentifier) {
            return front
        }
        if let savedPID = rememberedExternalPID,
           savedPID != ownPID,
           let savedApp = NSRunningApplication(processIdentifier: savedPID),
           !savedApp.isTerminated,
           !isSecretApp(savedApp),
           hasOnScreenWindow(pid: savedPID) {
            return savedApp
        }
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for entry in windows {
            guard (entry[kCGWindowLayer as String] as? Int) == 0,
                  let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
                  pid != ownPID,
                  let app = NSRunningApplication(processIdentifier: pid),
                  !app.isTerminated,
                  !isSecretApp(app) else {
                continue
            }
            return app
        }
        return nil
    }

    /// Returns true only when `pid` owns at least one layer-0 window currently visible on the active Space.
    private static func hasOnScreenWindow(pid: pid_t) -> Bool {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains { entry in
            (entry[kCGWindowLayer as String] as? Int) == 0
                && (entry[kCGWindowOwnerPID as String] as? pid_t) == pid
        }
    }

    static func isSecretApp(_ app: NSRunningApplication) -> Bool {
        guard let bundleID = app.bundleIdentifier?.lowercased() else { return false }
        return secretBundlePrefixes.contains { bundleID.hasPrefix($0) }
    }

    /// Decides whether pasting back into the source app should be the default primary action.
    public nonisolated static func shouldAllowPasteBack(
        source: MiniBoxCapturedSelection.Source,
        sourceAppPID: pid_t?,
        currentPID: pid_t,
        focusedElementIsEditable: Bool
    ) -> Bool {
        guard source == .selection, let sourceAppPID, sourceAppPID != currentPID else {
            return false
        }
        return focusedElementIsEditable
    }

    /// Captures the currently selected text in the active external app (AX first, modifier-safe `⌘C` fallback).
    /// Returns `nil` when nothing is selected or only password-manager secret text is focused.
    public static func captureSelectionOnly() async -> MiniBoxCapturedSelection? {
        await captureSelectionInternal().selection
    }

    /// Reads the screen-space AppKit rect of the current Accessibility selection range, if exposed by the frontmost app.
    /// Returns `nil` when AX is unavailable, when nothing is selected, or when the focused app doesn't publish range bounds.
    public static func captureSelectionScreenRect() -> CGRect? {
        guard !isRunningUnderTests, AXIsProcessTrusted() else { return nil }
        let system = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focused = focusedRef else {
            return nil
        }
        let element = focused as! AXUIElement
        var rangeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
              let rangeVal = rangeRef else {
            return nil
        }
        var boundsRef: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            rangeVal,
            &boundsRef
        ) == .success,
              let boundsAX = boundsRef else {
            return nil
        }
        var cgRect = CGRect.zero
        guard AXValueGetValue(boundsAX as! AXValue, .cgRect, &cgRect),
              cgRect.width.isFinite, cgRect.height.isFinite,
              cgRect.origin.x.isFinite, cgRect.origin.y.isFinite,
              cgRect.width >= 1, cgRect.height >= 1 else {
            return nil
        }
        let primaryMaxY = NSScreen.screens.first?.frame.maxY ?? 0
        guard primaryMaxY > 0 else { return nil }
        return CGRect(
            x: cgRect.origin.x,
            y: primaryMaxY - cgRect.origin.y - cgRect.height,
            width: cgRect.width,
            height: cgRect.height
        )
    }

    /// Captures the frontmost app's selected text, or falls back to clipboard text if nothing is selected.
    public static func captureFrontmostSelectionOrClipboard() async -> MiniBoxCapturedSelection {
        let result = await captureSelectionInternal()
        if let selected = result.selection {
            return selected
        }

        if let clip = readSafeClipboardText() {
            return MiniBoxCapturedSelection(
                text: clip,
                source: .clipboard,
                sourceAppName: result.appName,
                sourceAppPID: result.externalPID,
                canPasteBack: false
            )
        }

        return MiniBoxCapturedSelection(
            text: "",
            source: .empty,
            sourceAppName: result.appName,
            sourceAppPID: result.externalPID,
            canPasteBack: result.externalPID != nil && result.isEditable
        )
    }

    /// Captures the visible window of the frontmost external app (screenshot PNG + accurate Vision OCR),
    /// excluding MiniBox's own windows and password managers.
    public static func captureFrontmostExternalWindow() async -> MiniBoxCapturedScreenContext? {
        guard !isRunningUnderTests,
              CGPreflightScreenCaptureAccess(),
              let targetApp = resolveExternalApplication() else {
            return nil
        }
        let pid = targetApp.processIdentifier
        let fallbackAppName = targetApp.localizedName ?? rememberedExternalAppName
        let pointer = NSEvent.mouseLocation
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? 0
        let quartzPointer = CGPoint(x: pointer.x, y: primaryHeight - pointer.y)

        let windowTitle: String = await Task.detached(priority: .userInitiated) {
            readWindowTitle(pid: pid)
        }.value

        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else {
            return nil
        }
        let candidates = content.windows.filter {
            $0.owningApplication?.processID == pid
                && $0.windowLayer == 0
                && $0.frame.width > 200
                && $0.frame.height > 120
        }
        guard let window = candidates.first(where: { $0.frame.contains(quartzPointer) })
            ?? candidates.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else {
            return nil
        }

        let config = SCStreamConfiguration()
        let scale = min(2.0, 2_800.0 / max(1.0, window.frame.width))
        config.width = max(1, Int((window.frame.width * scale).rounded()))
        config.height = max(1, Int((window.frame.height * scale).rounded()))
        config.showsCursor = false

        let filter = SCContentFilter(desktopIndependentWindow: window)
        guard let cgImage = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) else {
            return nil
        }

        let sendableImage = SendableCGImageBox(image: cgImage)
        let title = (window.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? (window.title ?? windowTitle)
            : windowTitle
        let appName = fallbackAppName.isEmpty ? "Tela" : fallbackAppName

        return await Task.detached(priority: .userInitiated) {
            let text = recognizeText(in: sendableImage.image)
            let png = compactPNGData(for: sendableImage.image)
            return MiniBoxCapturedScreenContext(
                text: text,
                sourceAppName: appName,
                windowTitle: title,
                imagePNGData: png,
                imagePixelSize: CGSize(width: sendableImage.image.width, height: sendableImage.image.height)
            )
        }.value
    }

    /// A window on the photographed display: the app it belongs to, and its place from 0 to 1, from the bottom left.
    struct ScreenWindow: Equatable, Sendable {
        var app: String
        var frame: CGRect
    }

    /// A photo of the window under the pointer, and the text on it. On an empty desktop it is the whole display.
    /// Password managers and the MiniBox's own floating panels are left out of the picture. Nothing is saved.
    /// `frontWindowFirst`: the pointer is on a button of this app, so it says nothing about the subject.
    public static func captureScreenUnderPointer(frontWindowFirst: Bool = false) async -> MiniBoxCapturedScreenContext? {
        guard !isRunningUnderTests, CGPreflightScreenCaptureAccess() else { return nil }
        let pointer = NSEvent.mouseLocation, screens = NSScreen.screens
        guard let index = MiniBoxWindowPlacement.screenIndex(for: pointer, frames: screens.map(\.frame)),
              let number = screens[index].deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let display = content.displays.first(where: { $0.displayID == number.uint32Value }) else { return nil }
        let screen = screens[index], ownPID = ProcessInfo.processInfo.processIdentifier
        let hidden = content.applications.filter { app in
            app.processID == ownPID || NSRunningApplication(processIdentifier: app.processID).map(isSecretApp) == true
        }
        // By app and not by window: a panel that opens while the photo is taken is left out too.
        let filter = SCContentFilter(display: display, excludingApplications: hidden, exceptingWindows: content.windows.filter {
            $0.owningApplication?.processID == ownPID && $0.windowLayer == 0
        })
        let config = SCStreamConfiguration()
        let scale = min(screen.backingScaleFactor, 3_600 / max(1, screen.frame.width, screen.frame.height))
        config.width = max(1, Int((screen.frame.width * scale).rounded()))
        config.height = max(1, Int((screen.frame.height * scale).rounded()))
        config.showsCursor = false
        let secret = Set(hidden.map(\.processID)).subtracting([ownPID])
        let windows = windowsFrontToBack(on: display.frame, except: secret)
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) else { return nil }
        let boxed = SendableCGImageBox(image: image)
        let place = frontWindowFirst ? CGPoint(x: -1, y: -1) : CGPoint(x: (pointer.x - screen.frame.minX) / screen.frame.width, y: (pointer.y - screen.frame.minY) / screen.frame.height)
        return await Task.detached(priority: .userInitiated) {
            let pieces = readPieces(in: boxed.image), read = screenText(pieces, windows: windows, pointer: place)
            let photo = subjectPhoto(boxed.image, windows: windows, pointer: place)
            // Only counts: never the words or the names of the apps.
            Logger(subsystem: "com.tiago.minibox", category: "presentation").notice("photo \(photo.width)x\(photo.height), windows \(windows.count), texts \(pieces.count), left out \(secret.count)")
            return MiniBoxCapturedScreenContext(text: read.text, sourceAppName: read.app.isEmpty ? "Tela" : read.app,
                                                imagePNGData: compactPNGData(for: photo, maxSide: 2_600),
                                                imagePixelSize: CGSize(width: photo.width, height: photo.height))
        }.value
    }

    /// The app of the window under the pointer, or of the front one on that display. Nil for a password manager.
    package static func readableApp(frontWindowFirst: Bool) -> NSRunningApplication? {
        let pointer = NSEvent.mouseLocation, top = NSScreen.screens.first?.frame.maxY ?? 0, at = CGPoint(x: pointer.x, y: top - pointer.y)
        let display = NSScreen.screens.first { $0.frame.contains(pointer) }.map { CGRect(x: $0.frame.minX, y: top - $0.frame.maxY, width: $0.frame.width, height: $0.frame.height) }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let windows = list.compactMap { entry -> (pid_t, CGRect)? in
            guard (entry[kCGWindowLayer as String] as? Int) == 0, let pid = entry[kCGWindowOwnerPID as String] as? pid_t, pid != ProcessInfo.processInfo.processIdentifier,
                  let bounds = entry[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds),
                  frame.width > 200, frame.height > 120, display.map(frame.intersects) != false else { return nil }
            return (pid, frame)
        }
        let window = frontWindowFirst ? windows.first : windows.first { $0.1.contains(at) } ?? windows.first
        return window.flatMap { NSRunningApplication(processIdentifier: $0.0) }.flatMap { isSecretApp($0) ? nil : $0 }
    }

    private static func windowsFrontToBack(on display: CGRect, except secret: Set<pid_t>) -> [ScreenWindow] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return withoutBars(list.compactMap { entry in
            guard (entry[kCGWindowLayer as String] as? Int) == 0, let pid = entry[kCGWindowOwnerPID as String] as? pid_t, !secret.contains(pid),
                  let bounds = entry[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds),
                  frame.width > 200, frame.height > 120, frame.intersects(display) else { return nil }
            return ScreenWindow(app: entry[kCGWindowOwnerName as String] as? String ?? "", frame: CGRect(
                x: (frame.minX - display.minX) / display.width, y: 1 - (frame.maxY - display.minY) / display.height,
                width: frame.width / display.width, height: frame.height / display.height))
        })
    }

    /// In full screen a browser keeps its tabs in a window of their own, in front of the page. The page is the window.
    nonisolated static func withoutBars(_ windows: [ScreenWindow]) -> [ScreenWindow] {
        windows.filter { bar in
            !windows.contains { page in
                page.app == bar.app && abs(page.frame.minX - bar.frame.minX) < 0.002 && abs(page.frame.width - bar.frame.width) < 0.002
                    && page.frame.height > bar.frame.height * 3
            }
        }
    }

    /// The window under the pointer, or the front one. `windows` go from front to back.
    nonisolated private static func subject(of windows: [ScreenWindow], pointer: CGPoint) -> Int? {
        windows.firstIndex { $0.frame.contains(pointer) } ?? windows.indices.first
    }

    /// Only the subject's window. A model that sees the other windows mixes them in, whatever it is told.
    nonisolated static func subjectPhoto(_ image: CGImage, windows: [ScreenWindow], pointer: CGPoint) -> CGImage {
        guard let main = subject(of: windows, pointer: pointer) else { return image }
        let frame = windows[main].frame, width = CGFloat(image.width), height = CGFloat(image.height)
        let place = CGRect(x: frame.minX * width, y: (1 - frame.maxY) * height, width: frame.width * width, height: frame.height * height)
            .integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        return place.isEmpty ? image : image.cropping(to: place) ?? image
    }

    /// The text of the subject's window only, without what another window covers. With no window, everything that was read.
    nonisolated static func screenText(_ pieces: [ReadPiece], windows: [ScreenWindow], pointer: CGPoint) -> (text: String, app: String) {
        var groups = [[ReadPiece]](repeating: [], count: windows.count)
        for piece in pieces {
            let middle = CGPoint(x: piece.box.midX, y: piece.box.midY)
            if let index = windows.firstIndex(where: { $0.frame.contains(middle) }) { groups[index].append(piece) }
        }
        guard let main = subject(of: windows, pointer: pointer) else { return (lines(of: pieces, limit: 8_000), "") }
        return (lines(of: groups[main], limit: 8_000), windows[main].app)
    }

    private struct SelectionProbeResult {
        let selection: MiniBoxCapturedSelection?
        let externalPID: pid_t?
        let appName: String
        let isEditable: Bool
    }

    private static func captureSelectionInternal() async -> SelectionProbeResult {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let frontApp = NSWorkspace.shared.frontmostApplication
        let resolvedApp = resolveExternalApplication()
        let externalPID = resolvedApp?.processIdentifier
        let appName = resolvedApp?.localizedName
            ?? (externalPID != nil ? rememberedExternalAppName : "")

        // Skip password managers even if clipboard fallback could apply later
        if let frontApp, frontApp.processIdentifier != ownPID, isSecretApp(frontApp) {
            return SelectionProbeResult(selection: nil, externalPID: nil, appName: "", isEditable: false)
        }

        // If invoked from a MiniBox HUD (or MiniBox itself was frontmost), briefly return focus to the external app
        // so Accessibility and temporary ⌘C read that app's real selection instead of MiniBox's UI.
        if !isRunningUnderTests,
           frontApp?.processIdentifier == ownPID,
           let resolvedApp,
           resolvedApp.processIdentifier != ownPID,
           hasOnScreenWindow(pid: resolvedApp.processIdentifier) {
            let targetPID = resolvedApp.processIdentifier
            _ = resolvedApp.activate(options: [])
            for _ in 0..<6 {
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == targetPID { break }
                try? await Task.sleep(for: .milliseconds(25))
            }
            try? await Task.sleep(for: .milliseconds(35))
        }

        let axInfo = readFocusedAccessibilityInfo(targetPID: externalPID)
        if axInfo.isSecure {
            return SelectionProbeResult(
                selection: nil,
                externalPID: externalPID,
                appName: appName,
                isEditable: false
            )
        }
        if let axText = axInfo.selectedText,
           !axText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let canPaste = shouldAllowPasteBack(
                source: .selection,
                sourceAppPID: externalPID,
                currentPID: ownPID,
                focusedElementIsEditable: axInfo.isEditable
            )
            return SelectionProbeResult(
                selection: MiniBoxCapturedSelection(
                    text: axText,
                    source: .selection,
                    sourceAppName: appName,
                    sourceAppPID: externalPID,
                    canPasteBack: canPaste
                ),
                externalPID: externalPID,
                appName: appName,
                isEditable: axInfo.isEditable
            )
        }

        if !isRunningUnderTests,
           externalPID != nil,
           let copyText = await readSelectionViaTemporaryCopy(),
           !copyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // Electron/web apps often fail direct AXSelectedText even in editable inputs; allow paste-back when
            // AX either confirmed editability or returned no role at all.
            let canPaste = shouldAllowPasteBack(
                source: .selection,
                sourceAppPID: externalPID,
                currentPID: ownPID,
                focusedElementIsEditable: axInfo.isEditable || !axInfo.hasRole
            )
            return SelectionProbeResult(
                selection: MiniBoxCapturedSelection(
                    text: copyText,
                    source: .selection,
                    sourceAppName: appName,
                    sourceAppPID: externalPID,
                    canPasteBack: canPaste
                ),
                externalPID: externalPID,
                appName: appName,
                isEditable: axInfo.isEditable
            )
        }

        return SelectionProbeResult(
            selection: nil,
            externalPID: externalPID,
            appName: appName,
            isEditable: axInfo.isEditable
        )
    }

    public static func readSafeClipboardText(pasteboard: NSPasteboard = .general) -> String? {
        guard pasteboard.availableType(from: [.string]) != nil,
              pasteboard.availableType(from: [concealedType]) == nil,
              let text = pasteboard.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return text
    }

    /// A picture copied to the clipboard (an image file, a screenshot, an image from a page), with the text found in it.
    /// Nil when the copy is text: spreadsheets and documents also put a drawing of the same text on the clipboard.
    public static func captureClipboardImage(pasteboard: NSPasteboard = .general) async -> MiniBoxCapturedScreenContext? {
        guard pasteboard.availableType(from: [concealedType]) == nil,
              let source = clipboardImageSource(pasteboard),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let boxed = SendableCGImageBox(image: image)
        return await Task.detached(priority: .userInitiated) {
            MiniBoxCapturedScreenContext(text: recognizeText(in: boxed.image), sourceAppName: "Clipboard",
                                         imagePNGData: compactPNGData(for: boxed.image),
                                         imagePixelSize: CGSize(width: boxed.image.width, height: boxed.image.height))
        }.value
    }

    private static func clipboardImageSource(_ pasteboard: NSPasteboard) -> CGImageSource? {
        let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier],
        ]) as? [URL]
        if let file = files?.first { return CGImageSourceCreateWithURL(file as CFURL, nil) }
        if let text = readSafeClipboardText(pasteboard: pasteboard)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
           text.contains(where: \.isWhitespace) || URL(string: text)?.scheme?.hasPrefix("http") != true { return nil }
        guard let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff) else { return nil }
        return CGImageSourceCreateWithData(data as CFData, nil)
    }

    public static func copyToClipboard(_ text: String, pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    /// Copies `text` to the clipboard (as backup), hides the panel, restores focus to `targetPID`,
    /// waits until the target app is frontmost, and posts a synthetic `⌘V`.
    @discardableResult
    public static func pasteIntoPreviousApp(
        _ text: String,
        targetPID: pid_t?,
        collapseSelectionBeforePaste: Bool = false,
        hidePanel: @MainActor () -> Void
    ) async -> Bool {
        copyToClipboard(text)
        hidePanel()

        guard let targetPID, await activatePreviousApp(targetPID) else { return false }
        if collapseSelectionBeforePaste {
            guard postSyntheticKey(CGKeyCode(kVK_RightArrow), flags: []) else { return false }
            try? await Task.sleep(for: .milliseconds(25))
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == targetPID else { return false }
        }
        return postSyntheticKey(CGKeyCode(kVK_ANSI_V))
    }

    /// Undo belongs to the app that received the replacement. Never send it to a different window's app.
    @discardableResult
    public static func undoInPreviousApp(targetPID: pid_t) async -> Bool {
        guard await activatePreviousApp(targetPID) else { return false }
        return postSyntheticKey(CGKeyCode(kVK_ANSI_Z))
    }

    private static func activatePreviousApp(_ targetPID: pid_t) async -> Bool {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        guard AXIsProcessTrusted(),
              targetPID != ownPID,
              let targetApp = NSRunningApplication(processIdentifier: targetPID),
              !targetApp.isTerminated else {
            return false
        }

        _ = targetApp.activate(options: [])
        for _ in 0..<8 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == targetPID {
                break
            }
            try? await Task.sleep(for: .milliseconds(25))
        }
        // Give Electron/web views a brief settle window to restore selection focus before ⌘V.
        try? await Task.sleep(for: .milliseconds(60))

        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == targetPID else {
            return false
        }
        return true
    }

    // MARK: - Private Accessibility & Event Helpers

    private struct AXFocusInfo {
        let selectedText: String?
        let isEditable: Bool
        let hasRole: Bool
        var isSecure: Bool = false
    }

    private static func readFocusedAccessibilityInfo(targetPID: pid_t? = nil) -> AXFocusInfo {
        guard AXIsProcessTrusted() else {
            return AXFocusInfo(selectedText: nil, isEditable: false, hasRole: false)
        }

        func inspect(_ element: AXUIElement) -> AXFocusInfo {
            var subroleRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subroleRef) == .success,
               (subroleRef as? String) == (kAXSecureTextFieldSubrole as String) {
                return AXFocusInfo(selectedText: nil, isEditable: false, hasRole: true, isSecure: true)
            }

            var selectedRef: CFTypeRef?
            let selStatus = AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selectedRef)
            var selectedText = (selStatus == .success) ? (selectedRef as? String) : nil

            if selectedText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
                var rangeRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
                   let rangeRef,
                   CFGetTypeID(rangeRef) == AXValueGetTypeID() {
                    var strRef: CFTypeRef?
                    if AXUIElementCopyParameterizedAttributeValue(
                        element,
                        kAXStringForRangeParameterizedAttribute as CFString,
                        rangeRef,
                        &strRef
                    ) == .success,
                       let rangedText = strRef as? String {
                        selectedText = rangedText
                    }
                }
            }

            var roleRef: CFTypeRef?
            let roleStatus = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef)
            let role = (roleStatus == .success) ? (roleRef as? String) : nil

            var valueSettable = DarwinBoolean(false)
            let settableOK = AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &valueSettable) == .success

            let isEditable = (settableOK && valueSettable.boolValue) || (role.map { editableRoles.contains($0) } ?? false)
            return AXFocusInfo(selectedText: selectedText, isEditable: isEditable, hasRole: role != nil)
        }

        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        let focusStatus = AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &focusedRef
        )
        var bestInfo = AXFocusInfo(selectedText: nil, isEditable: false, hasRole: false)
        if focusStatus == .success, let focusedRef {
            bestInfo = inspect(focusedRef as! AXUIElement)
            if bestInfo.isSecure {
                return bestInfo
            }
            if let text = bestInfo.selectedText, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return bestInfo
            }
        }

        if let targetPID {
            let appElement = AXUIElementCreateApplication(targetPID)
            AXUIElementSetMessagingTimeout(appElement, 0.25)
            var appFocusedRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &appFocusedRef) == .success,
               let appFocusedRef {
                let appInfo = inspect(appFocusedRef as! AXUIElement)
                if appInfo.isSecure {
                    return appInfo
                }
                if let text = appInfo.selectedText, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return appInfo
                }
                if !bestInfo.hasRole && appInfo.hasRole {
                    bestInfo = appInfo
                }
            }
        }

        return bestInfo
    }

    private static func readSelectionViaTemporaryCopy() async -> String? {
        guard AXIsProcessTrusted() else { return nil }

        // Wait briefly for held trigger modifiers (⌥ / ⇧ / ⌃ from e.g. ⌥⇧E or ⌥⇧V) to clear
        // so the target app receives a pure ⌘C rather than ⌥⇧⌘C.
        let blockingFlags: CGEventFlags = [.maskAlternate, .maskShift, .maskControl]
        for _ in 0..<25 {
            let active = CGEventSource.flagsState(.hidSystemState).intersection(blockingFlags)
            if active.isEmpty { break }
            try? await Task.sleep(for: .milliseconds(15))
        }

        let pasteboard = NSPasteboard.general
        let priorChangeCount = pasteboard.changeCount
        let priorItems: [NSPasteboardItem] = (pasteboard.pasteboardItems ?? []).map { item in
            let clone = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) {
                    _ = clone.setData(data, forType: type)
                }
            }
            return clone
        }

        guard postSyntheticKey(CGKeyCode(kVK_ANSI_C)) else { return nil }

        var copied = false
        for _ in 0..<16 {
            try? await Task.sleep(for: .milliseconds(15))
            if pasteboard.changeCount != priorChangeCount {
                copied = true
                break
            }
        }
        guard copied else { return nil }

        let captured = pasteboard.availableType(from: [concealedType]) == nil
            ? pasteboard.string(forType: .string)
            : nil

        if !priorItems.isEmpty {
            pasteboard.clearContents()
            pasteboard.writeObjects(priorItems)
        } else {
            pasteboard.clearContents()
        }
        return captured
    }

    private struct SendableCGImageBox: @unchecked Sendable {
        let image: CGImage
    }

    private nonisolated static func readWindowTitle(pid: pid_t) -> String {
        guard AXIsProcessTrusted() else { return "" }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var winRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &winRef) == .success,
              let winRef,
              CFGetTypeID(winRef) == AXUIElementGetTypeID() else {
            return ""
        }
        var titleRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(winRef as! AXUIElement, kAXTitleAttribute as CFString, &titleRef) == .success,
              let title = titleRef as? String else {
            return ""
        }
        return String(title.prefix(120))
    }

    /// One piece of text that was read, with its place: 0 to 1, from the bottom left.
    typealias ReadPiece = (box: CGRect, text: String)

    private nonisolated static func recognizeText(in image: CGImage) -> String {
        lines(of: readPieces(in: image), limit: 8_000)
    }

    nonisolated static func readPieces(in image: CGImage) -> [ReadPiece] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["pt-BR", "en-US"]
        request.automaticallyDetectsLanguage = true
        request.usesLanguageCorrection = true
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return [] }
        return (request.results ?? []).compactMap { obs in
            obs.topCandidates(1).first.map { (box: obs.boundingBox, text: $0.string) }
        }
    }

    private nonisolated static func lines(of pieces: [ReadPiece], limit: Int) -> String {
        guard !pieces.isEmpty else { return "" }
        let sortedByY = pieces.sorted { $0.box.midY > $1.box.midY }
        var rows: [(midY: CGFloat, height: CGFloat, cells: [(box: CGRect, text: String)])] = []
        for piece in sortedByY {
            if let index = rows.firstIndex(where: { abs($0.midY - piece.box.midY) <= max(0.008, max($0.height, piece.box.height) * 0.55) }) {
                rows[index].cells.append(piece)
                let count = CGFloat(rows[index].cells.count)
                rows[index].midY = ((rows[index].midY * (count - 1)) + piece.box.midY) / count
                rows[index].height = max(rows[index].height, piece.box.height)
            } else {
                rows.append((midY: piece.box.midY, height: piece.box.height, cells: [piece]))
            }
        }
        var lines: [String] = []
        var total = 0
        for row in rows {
            let line = row.cells.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " | ")
            if total + line.count + 1 > limit { break }
            lines.append(line)
            total += line.count + 1
        }
        return lines.joined(separator: "\n")
    }

    private nonisolated static func compactPNGData(for image: CGImage, maxSide: CGFloat = 1_600) -> Data? {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let target: CGImage
        if max(width, height) > maxSide {
            let ratio = maxSide / max(width, height)
            let w = max(1, Int((width * ratio).rounded()))
            let h = max(1, Int((height * ratio).rounded()))
            guard let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(
                      data: nil,
                      width: w,
                      height: h,
                      bitsPerComponent: 8,
                      bytesPerRow: 0,
                      space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else {
                return nil
            }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            target = ctx.makeImage() ?? image
        } else {
            target = image
        }
        return NSBitmapImageRep(cgImage: target).representation(using: .png, properties: [:])
    }

    @discardableResult
    static func postSyntheticKey(_ keyCode: CGKeyCode, flags: CGEventFlags = .maskCommand) -> Bool {
        let source = CGEventSource(stateID: .privateState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return false
        }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }
}
