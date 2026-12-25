import AppKit
import MiniBoxCore
import MiniBoxPresentation
import Observation
import SwiftUI

/// The Image Studio of MiniBox: it makes and changes pictures. A question about a picture goes to the Chat, which is in the Veto.
@MainActor
public final class ImageStudioMiniApp: MiniApp {
    public let id = "studio"
    public let name = L("Estúdio de Imagem")
    public let tagline = L("Crie, refaça, recorte e compare imagens, com todas as versões guardadas.")
    public let symbolName = "wand.and.stars"
    public let accentColor = MiniBoxTheme.PlaceAccent.chat.color
    public let category: MiniAppCategory = .capture
    public let defaultHotkey: HotkeyDescriptor? = nil
    public let supportsStandaloneWindow = false

    /// Brings the place of the Studio to the front.
    public var onShow: (@MainActor () -> Void)?
    /// The latest SnapShot capture, so the Studio never opens on nothing.
    public var latestCapture: (@MainActor () -> MiniBoxImageStudioHandoff?)?
    let place = ImageStudioPlaceModel()
    private let ask: ChatDoor.Open

    public init(ask: @escaping ChatDoor.Open) { self.ask = ask }

    public var menuActions: [MiniAppMenuAction] {
        [MiniAppMenuAction(id: id, title: L("Abrir o Estúdio de Imagem"), symbolName: symbolName) { [weak self] in self?.triggerPrimaryAction() }]
    }

    public func triggerPrimaryAction() { onShow?() }

    /// Opens a picture as a new document. The same picture again keeps its versions.
    public func open(_ handoff: MiniBoxImageStudioHandoff) {
        place.open(handoff)
        onShow?()
    }

    public func makeMainView() -> AnyView? {
        AnyView(ImageStudioPlace(place: place, latest: latestCapture, ask: ask).environment(\.studioHasPlaceHeader, true))
    }

    public func makeSidebarSection(for placeID: String) -> AnyView? {
        guard MiniBoxCalmLook.isOn, let state = place.state, let library = state.library else { return nil }
        // The library is already open beside the canvas, and the places have their own rail.
        if state.isLibraryPeeking { return nil }
        return AnyView(ImageStudioSidebar(state: state, library: library, onRename: { _ in
            Task { await state.waitForOpen(); state.calmRenaming = true }
        }, calm: true, embedded: true))
    }

    public func makeHeaderActions(for placeID: String) -> AnyView? {
        MiniBoxCalmLook.isOn ? AnyView(ImageStudioPlaceHeader(place: place)) : nil
    }
}

/// The picture on the stage, with the conversation that keeps its requests.
@MainActor @Observable
final class ImageStudioPlaceModel {
    private(set) var session: PrismCardSession?
    private var empty: ChatImageStudioState?
    var state: ChatImageStudioState? { session?.imageStudio ?? empty }

    func open(_ handoff: MiniBoxImageStudioHandoff) {
        if let session, session.imageStudio?.original?.imageData == handoff.imagePNGData {
            session.openImageStudio(with: handoff)
            return
        }
        session = PrismCardSession(ingested: IngestedText(
            text: "", sourceAppName: handoff.sourceLabel, method: "Estúdio de Imagem", imagePNGData: handoff.imagePNGData,
            imagePixelSize: ChatImageStudioState.pixelSize(of: handoff.imagePNGData)))
        session?.openImageStudio(with: handoff)
        empty = nil
    }

    /// Loads the latest capture one time. Without one it keeps one empty stage.
    func prepare(latest: (@MainActor () -> MiniBoxImageStudioHandoff?)?) {
        guard session == nil, empty?.original == nil else { return }
        if let handoff = latest?() { open(handoff) } else if empty == nil { empty = ChatImageStudioState() }
    }

    /// The version on the stage, to ask about it in the Chat. With no question, the person writes it there.
    func question(_ instruction: String? = nil) -> MiniBoxAppMessage? {
        guard let state, let image = (state.selectedVersion ?? state.original)?.imageData else { return nil }
        let size = ChatImageStudioState.pixelSize(of: image) ?? .zero
        return MiniBoxAppMessage(.picture).with {
            $0.picture = image
            $0.width = Int(size.width)
            $0.height = Int(size.height)
            $0.source = state.sourceLabel.isEmpty ? L("Estúdio de Imagem") : state.sourceLabel
            $0.instruction = instruction
            $0.runs = instruction != nil
        }
    }
}

struct ImageStudioPlace: View {
    let place: ImageStudioPlaceModel
    let latest: (@MainActor () -> MiniBoxImageStudioHandoff?)?
    let ask: ChatDoor.Open

    var body: some View {
        ZStack {
            if let state = place.state {
                ChatImageStudioView(state: state, session: place.session, onOpenChat: { send(nil) }, onAskChat: { instruction, _ in send(instruction) })
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { place.prepare(latest: latest) }
        .onDrop(of: [.fileURL], isTargeted: nil, perform: drop)
    }

    private func send(_ instruction: String?) {
        if let message = place.question(instruction) { return ask(message) }
        ToastHUD.shared.show(title: L("Ainda não há imagem"), subtitle: L("Abra ou crie uma imagem antes de perguntar sobre ela"), symbolName: "photo",
                             accent: MiniBoxTheme.signalAmber)
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        let place = place
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url, let png = Self.pngData(at: url) else { return }
            let name = url.lastPathComponent
            Task { @MainActor in place.open(MiniBoxImageStudioHandoff(imagePNGData: png, sourceLabel: name)) }
        }
        return true
    }

    /// The picture of a dropped file as PNG, or nil when the file is not a picture.
    nonisolated static func pngData(at url: URL) -> Data? {
        guard let data = try? Data(contentsOf: url), let image = NSBitmapImageRep(data: data) else { return nil }
        return image.representation(using: .png, properties: [:])
    }
}
