import Foundation
import WatcherCore

private func ref(_ file: String, _ env: Env = .prd) -> WorkflowRef {
    WorkflowRef(repo: "acme/api", file: file, env: env, label: file)
}

private func pass(_ refs: [WorkflowRef], _ runner: GhRunner, concurrency: Int = 4) -> PollPass {
    final class Box: @unchecked Sendable { var value: PollPass? }
    let box = Box()
    runAsync { box.value = await poll(refs, runner: runner, concurrency: concurrency) }
    return box.value!
}

/// Fails with the error whose key appears in the request path, otherwise returns one failed run.
private func runner(_ errors: [String: GhError] = [:]) -> FakeRunner {
    FakeRunner { args in
        if let match = errors.first(where: { args[1].contains("/\($0.key)/") }) { throw match.value }
        return restRun()
    }
}

/// Counts how many calls are inside the runner at once.
private final class Gauge: @unchecked Sendable {
    private let lock = NSLock()
    private var current = 0
    private(set) var peak = 0

    func enter() {
        lock.withLock {
            current += 1
            peak = max(peak, current)
        }
    }

    func leave() {
        lock.withLock { current -= 1 }
    }
}

let pollerSuites: [(String, () -> Void)] = [
    ("workflowRefKey", {
        checkEqual(ref("d.yml").key, "acme/api/d.yml")
    }),
    ("notFoundStoredPerKey", {
        let result = pass([ref("gone.yml"), ref("ok.yml")],
                          runner(["gone.yml": GhError(kind: .notFound, message: "HTTP 404")]))
        checkEqual(result.results["acme/api/gone.yml"], .error("HTTP 404"))
        if case .run(let run)? = result.results["acme/api/ok.yml"] {
            checkEqual(run.id, 1002)
        } else {
            check(false, "no run for ok.yml: \(result.results)")
        }
        checkEqual(result.results.count, 2)
        checkEqual(result.attempted, 2)
        checkEqual(result.globalError, nil)
    }),
    ("noRunsStoredAsEntryNone", {
        let result = pass([ref("new.yml")], FakeRunner(#"{"total_count":0,"workflow_runs":[]}"#))
        checkEqual(result.results, ["acme/api/new.yml": Entry.none])
    }),
    ("otherErrorKeepsNoEntry", {
        let result = pass([ref("bad.yml"), ref("ok.yml")],
                          runner(["bad.yml": GhError(kind: .other, message: "boom")]))
        checkEqual(result.results.keys.sorted(), ["acme/api/ok.yml"])
        checkEqual(result.attempted, 2)
        checkEqual(result.globalError, nil)
    }),
    ("allGlobalErrorsSetGlobalError", {
        for kind: GhErrorKind in [.auth, .missing, .network, .rateLimit] {
            let result = pass([ref("a.yml"), ref("b.yml")],
                              runner(["a.yml": GhError(kind: kind, message: "first"),
                                      "b.yml": GhError(kind: kind, message: "second")]))
            checkEqual(result.globalError, "first")
            checkEqual(result.results, [:])
        }
        let silent = pass([ref("a.yml")], FakeRunner(error: GhError(kind: .auth)))
        checkEqual(silent.globalError, "auth")
    }),
    ("mixedGlobalErrorsNoGlobalError", {
        let auth = GhError(kind: .auth, message: "x")
        checkEqual(pass([ref("a.yml"), ref("b.yml")], runner(["a.yml": auth])).globalError, nil)
        let mixed = pass([ref("a.yml"), ref("b.yml")],
                         runner(["a.yml": auth, "b.yml": GhError(kind: .notFound, message: "404")]))
        checkEqual(mixed.globalError, nil)
    }),
    ("everyCallFailingSetsGlobalError", {
        let saml = GhError(kind: .other, message: "gh: Resource protected by organization SAML (HTTP 403)")
        let all = pass([ref("a.yml"), ref("b.yml")],
                       runner(["a.yml": saml, "b.yml": GhError(kind: .other, message: "gh: HTTP 502")]))
        checkEqual(all.globalError, saml.message)
        checkEqual(all.results, [:])
        let mixed = pass([ref("a.yml"), ref("b.yml")],
                         runner(["a.yml": GhError(kind: .auth, message: "x"), "b.yml": saml]))
        checkEqual(mixed.globalError, "x")
        // Unparseable output from every call is just as blind.
        check(pass([ref("a.yml")], FakeRunner("not json")).globalError != nil, "no global error")
    }),
    ("nothingToPoll", {
        checkEqual(pass([], FakeRunner()), PollPass(results: [:], globalError: nil, attempted: 0))
    }),
    ("hiddenEnvNotPolled", {
        let config = Config(repos: [RepoConfig(repo: "acme/api", workflows: [
            Workflow(file: "prd.yml", env: .prd, label: "P"),
            Workflow(file: "dev.yml", env: .dev, label: "D"),
        ])])
        let fake = runner()
        _ = pass(Engine(state: AppState(filter: .prd)).visibleRefs(config), fake)
        checkEqual(fake.calls, [latestRunArgs(repo: "acme/api", file: "prd.yml")])
    }),
    ("pollCapsConcurrency", {
        let gauge = Gauge()
        let slow = FakeRunner { _ in
            gauge.enter()
            defer { gauge.leave() }
            Thread.sleep(forTimeInterval: 0.02)
            return restRun()
        }
        let refs = (0..<12).map { ref("w\($0).yml") }
        checkEqual(pass(refs, slow, concurrency: 3).results.count, 12)
        checkEqual(slow.calls.count, 12)
        check(gauge.peak >= 2 && gauge.peak <= 3, "peak in flight: \(gauge.peak)")
    }),
]
