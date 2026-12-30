import Foundation
import WatcherCore

private let prdKey = "acme/api/prd.yml"
private let devKey = "acme/api/dev.yml"

private func workflow(_ file: String, _ env: Env = .prd) -> Workflow {
    Workflow(file: file, env: env, label: file.uppercased())
}

private func config(_ workflows: [Workflow] = [workflow("prd.yml"), workflow("dev.yml", .dev)]) -> Config {
    Config(repos: [RepoConfig(repo: "acme/api", workflows: workflows)])
}

private func run(_ id: Int = 1, _ conclusion: String? = "success", status: String = "completed",
                 attempt: Int = 1) -> Run {
    Run(id: id, status: status, conclusion: conclusion, createdAt: "2026-01-15T11:00:00Z",
        title: "t", url: "https://example.test/\(id)", branch: "main", attempt: attempt)
}

private func failed(_ id: Int, attempt: Int = 1) -> Entry {
    .run(run(id, "failure", attempt: attempt))
}

private func pass(_ results: [String: Entry]) -> PollPass {
    PollPass(results: results, globalError: nil, attempted: results.count)
}

private func apply(_ engine: inout Engine, _ results: [String: Entry], _ c: Config = config(),
                   baseline: Bool = false) -> [FailureNotice] {
    engine.apply(pass(results), config: c, now: 100, baseline: baseline)
}

/// An engine that has had a successful first result for both workflows.
private func watching(_ state: AppState = AppState(polling: true)) -> Engine {
    var engine = Engine(state: state)
    _ = apply(&engine, [prdKey: .run(run(1)), devKey: .run(run(2))])
    return engine
}

private func summary(_ entries: [Entry?], filter: Filter = .both) -> String {
    let workflows = entries.indices.map { workflow("w\($0).yml") }
    var state = AppState(filter: filter)
    for (i, entry) in entries.enumerated() {
        if let entry { state.last["acme/api/w\(i).yml"] = entry }
    }
    return Engine(state: state).summary(repo: config(workflows).repos[0])
}

private func overall(_ last: [String: Entry], filter: Filter = .both, polling: Bool = true,
                     error: String? = nil) -> OverallState {
    Engine(state: AppState(polling: polling, filter: filter, last: last)).overall(config(), error: error)
}

let engineSuites: [(String, () -> Void)] = [
    ("baselineIsSilent", {
        var engine = watching()
        checkEqual(apply(&engine, [prdKey: failed(10)], baseline: true), [])
        checkEqual(engine.state.notified, ["10:1"])
        checkEqual(apply(&engine, [prdKey: failed(10)]), [])
        var fresh = Engine(state: AppState())
        checkEqual(apply(&fresh, [prdKey: failed(10)], baseline: true), [])
        checkEqual(fresh.state.seen, [prdKey])
        checkEqual(fresh.state.notified, ["10:1"])
    }),
    ("relaunchNotifiesNewFailure", {
        let persisted = watching().state
        withTempDir { dir in
            let url = dir.appendingPathComponent("app-state.json")
            try saveAppState(persisted, at: url)
            var engine = Engine(state: loadAppState(at: url))
            let notices = apply(&engine, [prdKey: failed(10), devKey: .run(run(2))])
            checkEqual(notices, [FailureNotice(key: prdKey, repo: "acme/api", label: "PRD.YML",
                                               run: run(10, "failure"))])
        }
    }),
    ("newlyVisibleIsSilent", {
        var engine = watching()
        checkEqual(engine.setFilter(.prd, config: config()), false)
        checkEqual(engine.state.seen, [prdKey])
        checkEqual(engine.setFilter(.both, config: config()), true)
        checkEqual(apply(&engine, [devKey: failed(20)]), [])
        checkEqual(engine.state.notified, ["20:1"])
        checkEqual(apply(&engine, [devKey: failed(21)]).map(\.key), [devKey])
        checkEqual(engine.setFilter(.both, config: config()), false)
        checkEqual(engine.setFilter(.dev, config: config()), false)
        checkEqual(engine.setFilter(.prd, config: config()), true)
    }),
    ("staleResultForHiddenWorkflowIgnored", {
        var engine = watching()
        _ = engine.setFilter(.prd, config: config())
        checkEqual(apply(&engine, [devKey: failed(20)]), [])
        checkEqual(engine.state.seen, [prdKey])
        checkEqual(engine.state.last[devKey], .run(run(2)))
        checkEqual(engine.state.notified, [])
    }),
    ("newlyAddedWorkflowIsSilent", {
        var engine = watching()
        let added = config([workflow("prd.yml"), workflow("dev.yml", .dev), workflow("new.yml")])
        engine.configChanged(added)
        checkEqual(apply(&engine, ["acme/api/new.yml": failed(30)], added), [])
        checkEqual(engine.state.notified, ["30:1"])
        checkEqual(apply(&engine, ["acme/api/new.yml": failed(31)], added).map(\.run.id), [31])
    }),
    ("errorIsNotAFirstResult", {
        var engine = watching()
        let added = config([workflow("prd.yml"), workflow("dev.yml", .dev), workflow("new.yml")])
        engine.configChanged(added)
        checkEqual(apply(&engine, ["acme/api/new.yml": .error("HTTP 404")], added), [])
        check(!engine.state.seen.contains("acme/api/new.yml"), "an error marked the key seen")
        checkEqual(apply(&engine, ["acme/api/new.yml": failed(30)], added), [])
        checkEqual(engine.state.notified, ["30:1"])
        // An error does not unsee a workflow that already had a result.
        checkEqual(apply(&engine, [prdKey: .error("x")], added), [])
        checkEqual(apply(&engine, [prdKey: failed(31)], added).count, 1)
    }),
    ("envChangeHidingAWorkflowUnseesIt", {
        var engine = watching()
        _ = engine.setFilter(.prd, config: config())
        let moved = config([workflow("prd.yml", .dev), workflow("dev.yml", .dev)])
        engine.configChanged(moved)
        checkEqual(engine.state.seen, [])
        checkEqual(engine.state.last.keys.sorted(), [devKey, prdKey])
        checkEqual(engine.setFilter(.both, config: moved), true)
        checkEqual(apply(&engine, [prdKey: failed(20)], moved), [])
        checkEqual(engine.state.notified, ["20:1"])
    }),
    ("baselineUnseesWorkflowsWithoutAResult", {
        // One workflow's fetch errors during the baseline, the other returns no entry.
        for results: [String: Entry] in [[prdKey: .error("404")], [:]] {
            var engine = watching()
            checkEqual(apply(&engine, results, baseline: true), [])
            checkEqual(engine.state.seen, [])
            checkEqual(apply(&engine, [prdKey: failed(10), devKey: failed(11)]), [])
            checkEqual(engine.state.notified, ["10:1", "11:1"])
            checkEqual(apply(&engine, [prdKey: failed(12)]).count, 1)
        }
        var engine = watching()
        _ = apply(&engine, [prdKey: .run(run(1)), devKey: Entry.none], baseline: true)
        checkEqual(engine.state.seen.sorted(), [devKey, prdKey])
    }),
    ("removedWorkflowForgotten", {
        var engine = watching()
        engine.configChanged(config([workflow("prd.yml")]))
        checkEqual(engine.state.seen, [prdKey])
        checkEqual(engine.state.last.keys.sorted(), [prdKey])
        engine.configChanged(config())
        checkEqual(apply(&engine, [devKey: failed(40)]), [])
    }),
    ("missingConfigKeepsSeenAndLast", {
        var engine = watching()
        engine.configChanged(Config())
        checkEqual(engine.state.seen.sorted(), [devKey, prdKey])
        checkEqual(engine.state.last.keys.sorted(), [devKey, prdKey])
        // The file is back: a failure that happened meanwhile is still news.
        engine.configChanged(config())
        checkEqual(apply(&engine, [prdKey: failed(10)]).count, 1)
    }),
    ("newAttemptNotifiesOnce", {
        var engine = watching()
        checkEqual(apply(&engine, [prdKey: failed(10)]).count, 1)
        checkEqual(apply(&engine, [prdKey: failed(10)]), [])
        checkEqual(apply(&engine, [prdKey: failed(10, attempt: 2)]).map(\.run.notifyKey), ["10:2"])
        checkEqual(apply(&engine, [prdKey: failed(10, attempt: 2)]), [])
        checkEqual(engine.state.notified, ["10:1", "10:2"])
    }),
    ("onlyFailedRunsNotify", {
        var engine = watching()
        for entry: Entry in [.run(run(11, "cancelled")), .run(run(12, nil, status: "in_progress")),
                             .error("x"), Entry.none] {
            checkEqual(apply(&engine, [prdKey: entry]), [])
        }
        checkEqual(engine.state.notified, [])
        checkEqual(apply(&engine, [prdKey: .run(run(13, "timed_out")),
                                   devKey: .run(run(14, "startup_failure"))]).map(\.key),
                   [prdKey, devKey])
    }),
    ("applyMergesLast", {
        var engine = watching()
        engine.state.last["acme/api/other.yml"] = .error("kept")
        _ = engine.apply(pass([devKey: .error("404")]), config: config(), now: 1234, baseline: false)
        checkEqual(engine.state.last[prdKey], .run(run(1)))
        checkEqual(engine.state.last[devKey], .error("404"))
        checkEqual(engine.state.lastPoll, 1234)
        checkEqual(engine.state.seen.sorted(), [devKey, prdKey])
    }),
    ("noRunsKeptAsEntryNone", {
        var engine = Engine(state: AppState())
        _ = apply(&engine, [prdKey: Entry.none])
        check(engine.state.last.keys.contains(prdKey), "key missing from last")
        checkEqual(engine.state.last[prdKey], Entry.none)
        checkEqual(engine.state.seen, [prdKey])
        // Seen with no runs, so its first failure is news.
        checkEqual(apply(&engine, [prdKey: failed(10)]).count, 1)
        _ = apply(&engine, [prdKey: Entry.none])
        withTempDir { dir in
            let url = dir.appendingPathComponent("app-state.json")
            try saveAppState(engine.state, at: url)
            checkEqual(loadAppState(at: url).last[prdKey], Entry.none)
        }
    }),
    ("notifiedCappedAt200", {
        var engine = Engine(state: AppState(notified: (0..<200).map { "\($0):1" }))
        _ = apply(&engine, [prdKey: failed(500), devKey: failed(501)])
        checkEqual(engine.state.notified.count, 200)
        checkEqual(engine.state.notified.first, "2:1")
        checkEqual(Array(engine.state.notified.suffix(2)), ["500:1", "501:1"])
    }),
    ("summaryText", {
        let ok = Entry.run(run())
        let bad = failed(2)
        let busy = Entry.run(run(3, nil, status: "queued"))
        checkEqual(summary([ok, ok, ok, ok]), "🟢 4/4")
        checkEqual(summary([bad, ok, ok, ok]), "🔴 1 failed · 🟢 3")
        checkEqual(summary([busy, ok]), "🟡 1 running · 🟢 1")
        checkEqual(summary([.error("boom"), Entry.none]), "⚠ 1 error · ⚪ 1 other")
        checkEqual(summary([.run(run(4, "cancelled")), nil]), "⚪ 2 other")
        checkEqual(summary([nil, nil]), "⚪ 2 other")
        checkEqual(summary([ok, bad, busy, .error("x")]),
                   "🔴 1 failed · 🟡 1 running · ⚠ 1 error · 🟢 1")
        checkEqual(summary([]), "no workflows in this view")
        checkEqual(summary([ok], filter: .dev), "no workflows in this view")
        let engine = Engine(state: AppState(filter: .prd, last: [prdKey: ok, devKey: bad]))
        checkEqual(engine.summary(repo: config().repos[0]), "🟢 1/1")
    }),
    ("overallMapsVisibleWorkflows", {
        let ok = Entry.run(run())
        checkEqual(overall([prdKey: failed(1), devKey: ok]), .prdFailed)
        checkEqual(overall([prdKey: ok, devKey: failed(1)]), .devFailed)
        checkEqual(overall([prdKey: failed(1), devKey: ok], filter: .dev), .ok)
        checkEqual(overall([prdKey: ok, devKey: .error("x")]), .error)
        checkEqual(overall([prdKey: ok, devKey: .error("x")], filter: .prd), .ok)
        checkEqual(overall([prdKey: Entry.none]), .ok)
        checkEqual(overall([:]), .ok)
        checkEqual(overall(["gone/repo/x.yml": failed(1)]), .ok)
        checkEqual(overall([prdKey: ok], error: "gh auth login"), .error)
        checkEqual(overall([prdKey: failed(1)], polling: false), .paused)
    }),
    ("menuStatus", {
        func status(_ c: Config, polling: Bool = true, configError: String? = nil,
                    ghProblem: String? = nil, error: String? = nil) -> MenuStatus {
            Engine(state: AppState(polling: polling))
                .menuStatus(c, configError: configError, ghProblem: ghProblem, error: error)
        }
        let broken = "config.json is not valid JSON"
        let unreadable = MenuStatus(state: .error, text: "Deploy watcher: config.json cannot be read")
        checkEqual(status(Config(), configError: broken), unreadable)
        checkEqual(status(Config(), polling: false, configError: broken), unreadable)
        // A last good config is still watched.
        checkEqual(status(config(), configError: broken).state, .ok)
        let none = MenuStatus(state: .error, text: "Deploy watcher: No repos configured")
        checkEqual(status(Config()), none)
        checkEqual(status(config([])), none)
        checkEqual(status(Config(), polling: false).state, .paused)
        checkEqual(status(config()), MenuStatus(state: .ok, text: "All deploys are OK"))
        for polling in [true, false] {
            checkEqual(status(config(), polling: polling, ghProblem: "gh CLI not found"),
                       MenuStatus(state: .error, text: "Deploy watcher: gh CLI not found"))
        }
        checkEqual(status(config(), error: "x"),
                   MenuStatus(state: .error, text: "Deploy watcher: cannot check some deploys"))
        checkEqual(status(config(), polling: false),
                   MenuStatus(state: .paused, text: "Deploy watcher: polling is paused"))
    }),
    ("newlyVisibleRepos", {
        let engine = Engine(state: AppState(filter: .prd))
        let one = config([workflow("prd.yml")])
        checkEqual(engine.newlyVisibleRepos(from: Config(), to: one), ["acme/api"])
        checkEqual(engine.newlyVisibleRepos(from: one, to: one), [])
        checkEqual(engine.newlyVisibleRepos(from: one, to: Config()), [])
        // Hidden by the filter, so nothing to poll.
        checkEqual(engine.newlyVisibleRepos(from: one, to: config()), [])
        checkEqual(engine.newlyVisibleRepos(from: one, to: config([workflow("prd.yml"), workflow("b.yml")])),
                   ["acme/api"])
        let moved = config([workflow("prd.yml"), workflow("dev.yml")])
        checkEqual(engine.newlyVisibleRepos(from: config(), to: moved), ["acme/api"])
    }),
    ("rerunDetail", {
        let now = ISO8601DateFormatter().date(from: "2026-01-27T11:00:00Z")!
        var old = run(1, "failure")
        old.title = "Merge pull request #482 from a/b"
        checkEqual(rerunDetail(label: "PRD \u{b7} EU\u{202e}", run: old, now: now),
                   "PRD \u{b7} EU \u{b7} run from 12d ago \u{b7} #482")
    }),
    ("togglePrunesCollapsed", {
        var engine = Engine(state: AppState(collapsed: ["gone/repo"]))
        engine.toggle("other/repo", config: config())
        checkEqual(engine.state.collapsed, ["other/repo"])
        engine.toggle("acme/api", config: config())
        checkEqual(engine.state.collapsed, ["acme/api"])
        engine.toggle("acme/api", config: config())
        checkEqual(engine.state.collapsed, [])
    }),
    ("emptyConfigKeepsCollapsed", {
        var engine = Engine(state: AppState(collapsed: ["acme/api", "acme/web"]))
        engine.configChanged(Config())
        checkEqual(engine.state.collapsed, ["acme/api", "acme/web"])
        engine.toggle("acme/api", config: Config())
        checkEqual(engine.state.collapsed, ["acme/web"])
        engine.toggle("other/repo", config: Config())
        checkEqual(engine.state.collapsed, ["acme/web", "other/repo"])
        engine.configChanged(config())
        checkEqual(engine.state.collapsed, [])
    }),
    ("callsPerHour", {
        checkEqual(Engine.callsPerHour(visible: 28, interval: 60), 1680)
        checkEqual(Engine.callsPerHour(visible: 3, interval: 300), 36)
    }),
]
