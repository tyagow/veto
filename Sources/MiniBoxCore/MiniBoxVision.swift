import Foundation

/// Runs the work of Apple Vision away from the threads of Swift.
/// Vision holds the thread that asks until it ends, and it needs a thread of Swift to end. Swift has one for each core,
/// so a few pictures at the same time held them all and nothing in the app went on.
package enum MiniBoxVision {
    /// One picture at a time: Vision also reads one after the other.
    private static let queue = DispatchQueue(label: "com.tiago.apresentacao.vision", qos: .userInitiated)

    package static func run<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { done in queue.async { done.resume(returning: work()) } }
    }
}
