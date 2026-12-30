import Foundation

private let notifiedCap = 200

/// A failed run to announce. `key` is the workflow key.
public struct FailureNotice: Equatable {
    public var key: String
    public var repo: String
    public var label: String
    public var run: Run

    public init(key: String, repo: String, label: String, run: Run) {
        self.key = key
        self.repo = repo
        self.label = label
        self.run = run
    }
}

/// What the menu bar icon shows, and its tooltip.
public struct MenuStatus: Equatable {
    public var state: OverallState
    public var text: String

    public init(state: OverallState, text: String) {
        self.state = state
        self.text = text
    }
}

private func description(_ state: OverallState) -> String {
    switch state {
    case .paused: return "Deploy watcher: polling is paused"
    case .error: return "Deploy watcher: cannot check some deploys"
    case .prdFailed: return "A PRD deploy failed"
    case .devFailed: return "A DEV deploy failed"
    case .running: return "A deploy is running"
    case .ok: return "All deploys are OK"
    }
}

private func allRefs(_ c: Config) -> [WorkflowRef] {
    c.repos.flatMap { repo in
        repo.workflows.map { WorkflowRef(repo: repo.repo, file: $0.file, env: $0.env, label: $0.label) }
    }
}

/// Decides which failures are news, and applies polls, filter, config and collapse changes to
/// `AppState`.
///
/// `state.seen` holds the workflows that have had a result (a run, or no runs yet; not an error)
/// since they became visible and configured: the first result of any other workflow is a silent
/// baseline. A baseline pass also unsees the visible workflows it got no result for.
public struct Engine {
    public var state: AppState

    public init(state: AppState) {
        self.state = state
    }

    public func visibleRefs(_ c: Config) -> [WorkflowRef] {
        allRefs(c).filter { envVisible($0.env, state.filter) }
    }

    /// Repos with a workflow that `new` shows and `old` did not, so they are worth polling now.
    public func newlyVisibleRepos(from old: Config, to new: Config) -> Set<String> {
        let before = Set(visibleRefs(old).map(\.key))
        return Set(visibleRefs(new).filter { !before.contains($0.key) }.map(\.repo))
    }

    /// Merges a poll into the state and returns the failures to notify. The caller saves the state
    /// before sending them, so each run attempt is announced at most once.
    public mutating func apply(_ p: PollPass, config: Config, now: Double, baseline: Bool) -> [FailureNotice] {
        var notices: [FailureNotice] = []
        var seen = Set(state.seen)
        var unanswered: Set<String> = []
        // A pass can finish after the filter or the config changed; what is no longer shown is dropped.
        for ref in visibleRefs(config) {
            let key = ref.key
            guard let entry = p.results[key] else {
                unanswered.insert(key)
                continue
            }
            if case .run(let run) = entry, classify(run) == .failed, !state.notified.contains(run.notifyKey) {
                state.notified.append(run.notifyKey)
                if !baseline && seen.contains(key) {
                    notices.append(FailureNotice(key: key, repo: ref.repo, label: ref.label, run: run))
                }
            }
            if case .error = entry {
                unanswered.insert(key)
            } else if seen.insert(key).inserted {
                state.seen.append(key)
            }
            state.last[key] = entry
        }
        // Otherwise a failure from before the baseline would be announced by a later pass.
        if baseline { state.seen.removeAll { unanswered.contains($0) } }
        state.lastPoll = now
        state.notified = Array(state.notified.suffix(notifiedCap))
        return notices
    }

    /// Returns true when a workflow became visible, so it is worth polling now.
    public mutating func setFilter(_ f: Filter, config: Config) -> Bool {
        let before = Set(visibleRefs(config).map(\.key))
        state.filter = f
        let after = Set(visibleRefs(config).map(\.key))
        let hidden = Set(allRefs(config).map(\.key)).subtracting(after)
        state.seen.removeAll { hidden.contains($0) }
        return !after.isSubset(of: before)
    }

    public mutating func configChanged(_ c: Config) {
        let configured = Set(allRefs(c).map(\.key))
        let visible = Set(visibleRefs(c).map(\.key))
        // An empty config (e.g. the file briefly missing) must not forget what was seen.
        if !c.repos.isEmpty {
            state.seen.removeAll { !visible.contains($0) }
            state.last = state.last.filter { configured.contains($0.key) }
        }
        pruneCollapsed(c)
    }

    public mutating func toggle(_ repo: String, config: Config) {
        if let index = state.collapsed.firstIndex(of: repo) {
            state.collapsed.remove(at: index)
        } else {
            state.collapsed.append(repo)
        }
        pruneCollapsed(config, keep: repo)
    }

    /// Drops collapsed repos that are no longer configured. An empty config (e.g. the file briefly
    /// missing) must not wipe the list.
    private mutating func pruneCollapsed(_ c: Config, keep: String? = nil) {
        guard !c.repos.isEmpty else { return }
        let known = Set(c.repos.map(\.repo))
        state.collapsed.removeAll { !known.contains($0) && $0 != keep }
    }

    /// The menu bar state. Only visible workflows count; `error` is the last pass's global error.
    public func overall(_ c: Config, error: String?) -> OverallState {
        let items = visibleRefs(c).map { ($0.env, runClass($0.key)) }
        return overallState(items, polling: state.polling, error: error)
    }

    /// `overall`, except that it is never green when nothing is being watched or `gh` is unusable.
    /// `offHours`: polling is on but the schedule is closed, so the results may be stale.
    public func menuStatus(_ c: Config, configError: String?, ghProblem: String?,
                           error: String?, offHours: Bool = false) -> MenuStatus {
        if let ghProblem { return MenuStatus(state: .error, text: "Deploy watcher: \(ghProblem)") }
        if allRefs(c).isEmpty {
            if configError != nil {
                return MenuStatus(state: .error, text: "Deploy watcher: config.json cannot be read")
            }
            if state.polling {
                return MenuStatus(state: .error, text: "Deploy watcher: No repos configured")
            }
        }
        if state.polling && offHours {
            return MenuStatus(state: .paused, text: "Deploy watcher: outside active hours")
        }
        let overall = overall(c, error: error)
        return MenuStatus(state: overall, text: description(overall))
    }

    /// `nil` marks a workflow whose fetch failed.
    private func runClass(_ key: String) -> RunClass? {
        switch state.last[key] {
        case .run(let run)?: return classify(run)
        case .error?: return nil
        case Entry.none?, nil: return RunClass.none
        }
    }

    /// Compact status of a repo's visible workflows, worst first.
    public func summary(repo: RepoConfig) -> String {
        let classes = repo.workflows
            .filter { envVisible($0.env, state.filter) }
            .map { runClass(workflowKey(repo: repo.repo, file: $0.file)) }
        if classes.isEmpty { return "no workflows in this view" }
        let failed = classes.filter { $0 == .failed }.count
        let running = classes.filter { $0 == .running }.count
        let errors = classes.filter { $0 == nil }.count
        let success = classes.filter { $0 == .success }.count
        if success == classes.count { return "🟢 \(success)/\(success)" }
        var parts: [String] = []
        if failed > 0 { parts.append("🔴 \(failed) failed") }
        if running > 0 { parts.append("🟡 \(running) running") }
        if errors > 0 { parts.append("⚠ \(errors) error") }
        let other = classes.count - failed - running - errors - success
        if other > 0 { parts.append("⚪ \(other) other") }
        if success > 0 { parts.append("🟢 \(success)") }
        return parts.joined(separator: " · ")
    }

    public static func callsPerHour(visible: Int, interval: Int) -> Int {
        visible * 3600 / interval
    }

    /// Average over a week, counting only the hours `schedule` is open.
    public static func callsPerDay(visible: Int, interval: Int, schedule: Schedule) -> Int {
        visible * schedule.activeSecondsPerWeek / interval / 7
    }
}
