import Foundation

/// One request to the AI. It may start before it is needed: while the person still speaks, or while they read a question whose recommended answer is known.
@MainActor
final class PromptRun {
    let work: PromptWriter.Work
    private(set) var latest = PromptReply()
    private(set) var hasFailed = false
    var onPartial: (PromptReply) -> Void = { _ in }
    private var task: Task<PromptReply, Error>?

    init(_ work: PromptWriter.Work, _ writer: PromptWriter) {
        self.work = work
        task = Task { [weak self] in
            do {
                return try await writer.write(work) { partial in Task { @MainActor in self?.arrive(partial) } }
            } catch {
                self?.hasFailed = true
                throw error
            }
        }
    }

    private func arrive(_ partial: PromptReply) {
        latest = partial
        onPartial(partial)
    }

    func reply() async throws -> PromptReply {
        guard let task else { throw CancellationError() }
        return try await task.value
    }

    func cancel() { task?.cancel(); hasFailed = true }
}
