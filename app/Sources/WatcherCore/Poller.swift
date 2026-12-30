import Foundation

/// One configured workflow, as something to poll.
public struct WorkflowRef: Equatable, Sendable {
    public var repo: String
    public var file: String
    public var env: Env
    public var label: String

    public var key: String { workflowKey(repo: repo, file: file) }

    public init(repo: String, file: String, env: Env, label: String) {
        self.repo = repo
        self.file = file
        self.env = env
        self.label = label
    }
}

/// What one round of `gh` calls gave. A workflow without a result keeps its last good entry.
public struct PollPass: Equatable {
    public var results: [String: Entry]
    public var globalError: String?
    public var attempted: Int

    public init(results: [String: Entry], globalError: String?, attempted: Int) {
        self.results = results
        self.globalError = globalError
        self.attempted = attempted
    }
}

/// Failures that are not about one workflow.
private let globalKinds: Set<GhErrorKind> = [.auth, .missing, .network, .rateLimit]

private struct Outcome: Sendable {
    var entry: Entry?
    var globalError: String?
}

/// `gh` calls block their thread until it exits, so they stay off the cooperative pool.
private let ghQueue = DispatchQueue(label: "gh-deploy-watcher.poll", qos: .utility,
                                    attributes: .concurrent)

private func fetchOffPool(_ ref: WorkflowRef, runner: GhRunner) async -> Outcome {
    await withCheckedContinuation { continuation in
        ghQueue.async { continuation.resume(returning: fetch(ref, runner: runner)) }
    }
}

private func fetch(_ ref: WorkflowRef, runner: GhRunner) -> Outcome {
    do {
        let run = try latestRun(repo: ref.repo, file: ref.file, runner: runner)
        return Outcome(entry: run.map(Entry.run) ?? Entry.none)
    } catch let error as GhError {
        let message = error.message.isEmpty ? error.kind.rawValue : error.message
        if error.kind == .notFound { return Outcome(entry: .error(message)) }
        return Outcome(globalError: globalKinds.contains(error.kind) ? message : nil)
    } catch {
        return Outcome()
    }
}

/// Fetches the latest run of every ref, with at most `concurrency` calls in flight.
/// `globalError` is set only when every call failed for a reason that affects all of them.
public func poll(_ refs: [WorkflowRef], runner: GhRunner, concurrency: Int = 4) async -> PollPass {
    let outcomes = await withTaskGroup(of: (Int, Outcome).self) { group in
        var outcomes = [Outcome](repeating: Outcome(), count: refs.count)
        for (index, ref) in refs.enumerated() {
            if index >= max(1, concurrency), let (done, outcome) = await group.next() {
                outcomes[done] = outcome
            }
            group.addTask { (index, await fetchOffPool(ref, runner: runner)) }
        }
        for await (done, outcome) in group {
            outcomes[done] = outcome
        }
        return outcomes
    }

    var results: [String: Entry] = [:]
    for (ref, outcome) in zip(refs, outcomes) {
        results[ref.key] = outcome.entry
    }
    let errors = outcomes.compactMap(\.globalError)
    return PollPass(results: results,
                    globalError: errors.count == refs.count ? errors.first : nil,
                    attempted: refs.count)
}
