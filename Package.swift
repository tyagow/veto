// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Veto",
    platforms: [.macOS(.v14)],
    products: [
        // The binary keeps the first name of the app, Apresentacao, so macOS keeps the permissions of an installed copy.
        .executable(name: "Apresentacao", targets: ["ApresentacaoApp"])
    ],
    targets: [
        // Pure logic: scales, voices and the rules that need no window.
        .target(name: "MiniBoxSharedCore", path: "Sources/MiniBoxSharedCore"),
        // Shared by every module: AI providers, windows, theme, voice, screen capture.
        .target(
            name: "MiniBoxCore",
            dependencies: ["MiniBoxSharedCore"],
            path: "Sources/MiniBoxCore",
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("Vision"),
                .linkedFramework("Speech")
            ]
        ),
        // The full-screen presentation.
        .target(
            name: "MiniBoxPresentation",
            dependencies: ["MiniBoxCore"],
            path: "Sources/MiniBoxPresentation",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("Vision")
            ]
        ),
        // The brainstorm studio: voice, floating options and a plan.
        .target(name: "MiniBoxBrainstorm", dependencies: ["MiniBoxCore", "MiniBoxPresentation"], path: "Sources/MiniBoxBrainstorm"),
        // From a loose thought to a good prompt, with the conversation it goes to.
        .target(name: "MiniBoxPrompt", dependencies: ["MiniBoxCore", "MiniBoxPresentation", "VetoReading"], path: "Sources/MiniBoxPrompt"),
        // The essence of a text, and who can read it. No AppKit.
        .target(name: "VetoReading", path: "Sources/VetoReading"),
        // Refine: rewrites the selected text.
        .target(
            name: "MiniBoxRefine",
            dependencies: ["MiniBoxCore"],
            path: "Sources/MiniBoxRefine",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("ApplicationServices")
            ]
        ),
        // The Chat, Explain, the audio player and the Image Studio.
        .target(
            name: "PrismTool",
            dependencies: ["MiniBoxCore", "MiniBoxPresentation"],
            path: "Sources/PrismTool",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("WebKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("NaturalLanguage"),
                .linkedFramework("Carbon"),
                .linkedFramework("ApplicationServices")
            ]
        ),
        .executableTarget(
            name: "ApresentacaoApp",
            dependencies: ["MiniBoxCore", "MiniBoxPresentation", "MiniBoxBrainstorm", "MiniBoxPrompt", "MiniBoxRefine", "PrismTool"],
            path: "Sources/ApresentacaoApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        // Invisible windows, no focus and a private pasteboard while tests run.
        .target(name: "QuietTestDesk", path: "Tests/QuietTestDesk", linkerSettings: [.linkedFramework("AppKit")]),
        .testTarget(
            name: "VetoTests",
            dependencies: [
                "QuietTestDesk", "MiniBoxSharedCore", "MiniBoxCore", "MiniBoxPresentation", "MiniBoxBrainstorm",
                "MiniBoxPrompt", "MiniBoxRefine", "PrismTool", "VetoReading", "ApresentacaoApp"
            ],
            path: "Tests/VetoTests"
        )
    ],
    swiftLanguageModes: [.v6]
)
