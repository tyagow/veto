import Foundation

/// The app that runs this shared code. Its name comes from its own bundle, so one text is right in MiniBox and in the Veto.
public enum MiniBoxHost {
    public static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "MiniBox"
}
