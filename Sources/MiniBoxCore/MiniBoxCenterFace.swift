import Foundation

/// What one app shows on the shared dot: its mark, its words and what a click does. The light, the orbit and the motion
/// are the same in every app.
public struct MiniBoxCenterFace: Sendable {
    public enum Drawing: Sendable { case orbit, trace }
    package let drawing: Drawing
    let name: String
    let mark: String
    /// The action that a click on the dot starts, and how the dot names it.
    let clickID: String
    let clickTitle: String
    let clickHint: String
    /// The actions of the first ring, in order, or of the card beside the dot of Veto. The others stay behind "Mais".
    let first: [String]
    let wayBack: String
    /// The eye and hand strip needs the camera models in memory.
    let usesCamera: Bool

    public init(name: String, mark: String, clickID: String, clickTitle: String, clickHint: String, first: [String], wayBack: String,
                usesCamera: Bool = false, drawing: Drawing = .orbit) {
        self.drawing = drawing
        self.name = name
        self.mark = mark
        self.clickID = clickID
        self.clickTitle = clickTitle
        self.clickHint = clickHint
        self.first = first
        self.wayBack = wayBack
        self.usesCamera = usesCamera
    }

    public static let miniBox = Self(
        name: L("Central do MiniBox"), mark: "dot.radiowaves.left.and.right", clickID: "ticker", clickTitle: L("Abrir o Radar"), clickHint: L("Clique para abrir o Radar."),
        first: ["ticker", "accounts", "fleet", "snapshot", "place.meetings", "place.studio", "place.replay"],
        wayBack: L("Volta no menu do MiniBox, na barra do Mac"), usesCamera: true)
}
