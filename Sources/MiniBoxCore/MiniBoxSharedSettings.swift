import Foundation

/// Where the things a person makes are kept: folders, what the assistant remembers, the voice. Two apps of this family use
/// one place, so each app says which one before anything is read.
@MainActor
public enum MiniBoxSharedSettings {
    public static var defaults: UserDefaults = .standard
}
