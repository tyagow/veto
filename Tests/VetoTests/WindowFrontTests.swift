import AppKit
import Foundation
import Testing
@testable import MiniBoxCore

@MainActor
@Suite("MiniBox never moves the user to another desktop")
struct WindowFrontTests {
    @Test("A window comes to the desktop in use, also over an app in full screen")
    func comesHere() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.collectionBehavior = [.fullScreenPrimary, .managed]
        window.prepareForCurrentSpace()
        #expect(window.collectionBehavior.contains([.moveToActiveSpace, .fullScreenAuxiliary]))
        #expect(!window.collectionBehavior.contains(.fullScreenPrimary))

        let everywhere = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.nonactivatingPanel], backing: .buffered, defer: false)
        defer { everywhere.close() }
        everywhere.collectionBehavior = [.canJoinAllSpaces]
        everywhere.prepareForCurrentSpace()
        // AppKit raises an exception when a window has both.
        #expect(!everywhere.collectionBehavior.contains(.moveToActiveSpace))
    }

    @Test("showHere temporarily joins the active Space, then unpins so the window stays on this desktop")
    func showHerePinsToCurrentSpaceAfterActivating() async throws {
        let primaryWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 220), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        primaryWindow.isReleasedWhenClosed = false
        defer { primaryWindow.close() }
        primaryWindow.collectionBehavior = [.moveToActiveSpace, .fullScreenPrimary]
        primaryWindow.showHere(restoreFullScreenPrimary: true)

        #expect(primaryWindow.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(primaryWindow.collectionBehavior.contains(.fullScreenAuxiliary))
        #expect(!primaryWindow.collectionBehavior.contains(.moveToActiveSpace))

        for _ in 0..<100 where primaryWindow.collectionBehavior.contains(.canJoinAllSpaces) {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(!primaryWindow.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(!primaryWindow.collectionBehavior.contains(.moveToActiveSpace))
        #expect(primaryWindow.collectionBehavior.contains(.fullScreenPrimary))
        #expect(primaryWindow.collectionBehavior.contains(.fullScreenAllowsTiling))

        let auxiliaryWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 220), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        auxiliaryWindow.isReleasedWhenClosed = false
        defer { auxiliaryWindow.close() }
        auxiliaryWindow.collectionBehavior = [.moveToActiveSpace]
        auxiliaryWindow.showHere()
        for _ in 0..<100 where auxiliaryWindow.collectionBehavior.contains(.canJoinAllSpaces) {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(!auxiliaryWindow.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(!auxiliaryWindow.collectionBehavior.contains(.moveToActiveSpace))
        #expect(auxiliaryWindow.collectionBehavior.contains(.fullScreenAuxiliary))
        #expect(!auxiliaryWindow.collectionBehavior.contains(.fullScreenPrimary))

        let everywhere = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.nonactivatingPanel], backing: .buffered, defer: false)
        defer { everywhere.close() }
        everywhere.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        everywhere.showHere()
        try await Task.sleep(for: .milliseconds(25))
        #expect(everywhere.collectionBehavior.contains(.canJoinAllSpaces))
    }

    @Test("Only showHere makes MiniBox the active app")
    func oneWayToTheFront() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let files = FileManager.default.enumerator(at: root.appendingPathComponent("Sources"), includingPropertiesForKeys: nil)
        let allowed = ["MiniBoxWindowFront.swift"]
        var found: [String] = []
        while let file = files?.nextObject() as? URL {
            guard file.pathExtension == "swift", !allowed.contains(file.lastPathComponent) else { continue }
            let text = try String(contentsOf: file, encoding: .utf8)
            if text.contains("NSApp.activate(") || text.contains("NSApp?.activate(") { found.append(file.lastPathComponent) }
        }
        #expect(found.isEmpty, "\(found)")
    }

    @Test("Passive windows never claim keys, and tests never present windows")
    func quietDesktop() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let keys = /\.(?:makeKey(?:Window|AndOrderFront)?|makeMain(?:Window)?|becomeKey(?:Window)?|makeFirstResponder|becomeFirstResponder|activate|showHere|runModal)\s*\(/
        for path in ["MiniBoxCore/ToastHUD", "MiniBoxCore/FluidPanelHost", "MiniBoxCore/MiniBoxCenterWindow"] {
            var source = try String(contentsOf: root.appendingPathComponent("Sources/\(path).swift"), encoding: .utf8)
            if path.hasSuffix("/MiniBoxCenterWindow") { source = source.components(separatedBy: "func open(atPointer")[0] }
            #expect(source.firstMatch(of: keys) == nil, "\(path)")
        }
        let files = FileManager.default.enumerator(at: root.appendingPathComponent("Tests"), includingPropertiesForKeys: nil)
        while let file = files?.nextObject() as? URL {
            guard file.pathExtension == "swift", file.lastPathComponent != "WindowFrontTests.swift" else { continue }
            let source = try String(contentsOf: file, encoding: .utf8)
            #expect(source.firstMatch(of: keys) == nil, "\(file.lastPathComponent)")
            #expect(source.firstMatch(of: /\.(?:orderWindow|orderFront(?:Regardless)?)\s*\(/) == nil, "\(file.lastPathComponent)")
        }
    }
}
