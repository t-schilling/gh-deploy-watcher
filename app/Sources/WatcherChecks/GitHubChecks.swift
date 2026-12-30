import Foundation
import WatcherCore

/// Records each call. Answers with `out`/`error`, or with `respond` when the answer depends on the
/// args. `poll` calls it from several threads at once.
final class FakeRunner: GhRunner, @unchecked Sendable {
    private let respond: @Sendable ([String]) throws -> String
    private let lock = NSLock()
    private var recorded: [[String]] = []

    var calls: [[String]] { lock.withLock { recorded } }

    init(respond: @escaping @Sendable ([String]) throws -> String) {
        self.respond = respond
    }

    convenience init(_ out: String = "", error: GhError? = nil) {
        self.init { _ in
            if let error { throw error }
            return out
        }
    }

    func run(_ args: [String]) throws -> String {
        lock.withLock { recorded.append(args) }
        return try respond(args)
    }
}

private func kind(_ body: () throws -> Void) -> GhErrorKind? {
    do {
        try body()
        return nil
    } catch let error as GhError {
        return error.kind
    } catch {
        check(false, "not a GhError: \(error)")
        return nil
    }
}

private func latest(_ out: String) throws -> Run? {
    try latestRun(repo: "acme/api", file: "d.yml", runner: FakeRunner(out))
}

/// `tests/fixtures/run_list_failure.json` with the REST field names.
func restRun(_ overrides: [String: Any] = [:]) -> String {
    var run: [String: Any] = [
        "id": 1002, "status": "completed", "conclusion": "failure",
        "created_at": "2026-01-15T11:00:00Z",
        "display_title": "Merge pull request #13 from acme/fix",
        "html_url": "https://github.com/acme/api/actions/runs/1002", "head_branch": "main",
    ]
    run.merge(overrides) { _, new in new }
    let body: [String: Any] = ["total_count": 1, "workflow_runs": [run]]
    let data = try! JSONSerialization.data(withJSONObject: body)
    return String(decoding: data, as: UTF8.self)
}

/// Runs `body` with a temp dir holding an executable `gh` shell script.
private func withFakeGh(_ script: String, _ body: (URL) throws -> Void) {
    withTempDir { dir in
        let gh = dir.appendingPathComponent("gh")
        try Data("#!/bin/sh\n\(script)\n".utf8).write(to: gh)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: gh.path)
        try body(dir)
    }
}

private func ghRunner(_ dir: URL, timeout: TimeInterval = 10) -> ProcessGhRunner {
    ProcessGhRunner(extraPath: [], timeout: timeout, environment: ["PATH": dir.path])
}

/// Read-only: one `latestRun` against the first configured workflow, only with `GHDW_LIVE=1`.
private func liveLatestRun() {
    guard ProcessInfo.processInfo.environment["GHDW_LIVE"] == "1" else { return }
    do {
        let config = try loadConfig(at: configDir().appendingPathComponent("config.json"))
        guard let repo = config.repos.first(where: { !$0.workflows.isEmpty }),
              let workflow = repo.workflows.first else {
            check(false, "no workflow configured")
            return
        }
        let run = try latestRun(repo: repo.repo, file: workflow.file, runner: ProcessGhRunner())
        check(run != nil, "no run returned")
        if let run { print("live: run \(run.id) \(run.status) \(run.conclusion ?? "-") attempt \(run.attempt)") }
    } catch {
        check(false, "live latestRun failed: \(error)")
    }
}

let githubSuites: [(String, () -> Void)] = [
    ("classifyErrorKinds", {
        let cases: [(String, GhErrorKind)] = [
            ("gh: Not Found (HTTP 404)", .notFound),
            ("HTTP 404", .notFound),
            ("To get started with GitHub CLI, please run: gh auth login", .auth),
            ("bad authentication", .auth),
            ("API Rate Limit exceeded", .rateLimit),
            ("could not resolve host: api.github.com", .network),
            ("i/o timeout", .network),
            ("network is unreachable", .network),
            ("error connecting to api.github.com", .network),
            ("check your internet connection or https://githubstatus.com", .network),
            ("dial tcp: lookup api.github.com: no such host", .network),
            ("dial tcp 1.2.3.4:443: connect: Connection refused", .network),
            ("net/http: TLS handshake timeout", .network),
            ("gh: Bad credentials (HTTP 401)", .auth),
            ("gh: Requires authentication (HTTP 401)", .auth),
            ("BAD CREDENTIALS", .auth),
            ("boom", .other),
        ]
        for (message, expected) in cases {
            check(classifyError(message) == expected, "\(message) -> \(classifyError(message))")
        }
        checkEqual(GhErrorKind.notFound.rawValue, "not_found")
        checkEqual(GhErrorKind.rateLimit.rawValue, "rate_limit")
    }),
    ("latestRunArgsSingleCall", {
        let expected = ["api", "repos/acme/api/actions/workflows/deploy-prd-eu.yaml/runs?per_page=1"]
        checkEqual(latestRunArgs(repo: "acme/api", file: "deploy-prd-eu.yaml"), expected)
        let runner = FakeRunner(restRun())
        _ = try? latestRun(repo: "acme/api", file: "deploy-prd-eu.yaml", runner: runner)
        checkEqual(runner.calls, [expected])
        checkEqual(latestRunArgs(repo: "a/b", file: "my deploy?#%.yml")[1],
                   "repos/a/b/actions/workflows/my%20deploy%3F%23%25.yml/runs?per_page=1")
    }),
    ("latestRunParses", {
        do {
            checkEqual(try latest(restRun()), Run(
                id: 1002, status: "completed", conclusion: "failure",
                createdAt: "2026-01-15T11:00:00Z", title: "Merge pull request #13 from acme/fix",
                url: "https://github.com/acme/api/actions/runs/1002", branch: "main", attempt: 1))
            checkEqual(try latest(restRun(["run_attempt": 2]))?.attempt, 2)
            checkEqual(try latest(restRun(["run_attempt": true]))?.attempt, 1)
            checkEqual(try latest(restRun(["conclusion": NSNull()]))?.conclusion, nil)
            checkEqual(try latest(restRun(["conclusion": ""]))?.conclusion, nil)
            checkEqual(try latest(restRun(["head_branch": NSNull()]))?.branch, "")
            let dirty = try latest(restRun(["display_title": "a\u{1b}|b\u{202e}\n c",
                                            "head_branch": "ma|in\u{7}"]))
            checkEqual(dirty?.title, "ab c")
            checkEqual(dirty?.branch, "main")
        } catch {
            check(false, "unexpected error: \(error)")
        }
    }),
    ("latestRunEmptyIsNil", {
        do {
            checkEqual(try latest(#"{"total_count":0,"workflow_runs":[]}"#), nil)
        } catch {
            check(false, "unexpected error: \(error)")
        }
    }),
    ("latestRunBadJsonIsOther", {
        for bad in ["not json", "[]", "{}", #"{"workflow_runs":[{"foo":1}]}"#,
                    #"{"workflow_runs":[1]}"#, restRun(["id": "7"]), restRun(["id": true])] {
            do {
                _ = try latest(bad)
                check(false, "accepted \(bad)")
            } catch let error as GhError {
                checkEqual(error.kind, .other)
                check(error.message.hasPrefix("unexpected gh output: "), error.message)
            } catch {
                check(false, "not a GhError: \(error)")
            }
        }
    }),
    ("rerunFailedArgsAndCall", {
        let expected = ["run", "rerun", "42", "--failed", "--repo", "acme/api"]
        checkEqual(rerunFailedArgs(repo: "acme/api", runId: 42), expected)
        let runner = FakeRunner()
        checkEqual(kind { try rerunFailed(repo: "acme/api", runId: 42, runner: runner) }, nil)
        checkEqual(runner.calls, [expected])
        let bad = FakeRunner(error: GhError(kind: .auth, message: "x"))
        checkEqual(kind { try rerunFailed(repo: "acme/api", runId: 42, runner: bad) }, .auth)
    }),
    ("listRepos", {
        let runner = FakeRunner("acme/api\nacme/web\n\n")
        checkEqual((try? listRepos(runner: runner)) ?? [], ["acme/api", "acme/web"])
        checkEqual(runner.calls, [[
            "api", "--paginate",
            "user/repos?per_page=100&affiliation=owner,collaborator,organization_member",
            "--jq", ".[].full_name",
        ]])
    }),
    ("listWorkflowsUnfiltered", {
        let runner = FakeRunner("Deploy\t.github/workflows/deploy.yml\tactive\n"
            + "Deploy old\t.github/workflows/deploy-old.yml\tdisabled_manually\n")
        checkEqual((try? listWorkflows(repo: "acme/api", runner: runner)) ?? [], [
            WorkflowInfo(name: "Deploy", path: ".github/workflows/deploy.yml", state: "active"),
            WorkflowInfo(name: "Deploy old", path: ".github/workflows/deploy-old.yml",
                         state: "disabled_manually"),
        ])
        checkEqual(runner.calls, [[
            "api", "--paginate", "repos/acme/api/actions/workflows",
            "--jq", ".workflows[]|[.name,.path,.state]|@tsv",
        ]])
        checkEqual(kind { _ = try listWorkflows(repo: "a/b", runner: FakeRunner("only\ttwo\n")) }, .other)
    }),
    ("authAndLogin", {
        let runner = FakeRunner()
        check(authOK(runner: runner), "auth should be ok")
        checkEqual(runner.calls, [["auth", "status"]])
        check(!authOK(runner: FakeRunner(error: GhError(kind: .auth, message: "x"))), "auth should fail")
        let login = FakeRunner("octocat\n")
        checkEqual(try? currentLogin(runner: login), "octocat")
        checkEqual(login.calls, [["api", "user", "--jq", ".login"]])
    }),
    ("ghStatusMapping", {
        func status(_ error: GhError, authOK: Bool = false) -> GhStatus {
            ghStatus(runner: FakeRunner { args in
                if args.first == "auth" && authOK { return "" }
                throw error
            })
        }
        checkEqual(ghStatus(runner: FakeRunner("octocat\n")), .loggedIn("octocat"))
        checkEqual(status(GhError(kind: .missing, message: "gh CLI not found")), .missing("gh CLI not found"))
        checkEqual(status(GhError(kind: .auth, message: "x")), .notLoggedIn)
        checkEqual(status(GhError(kind: .network, message: "n")), .unknown("n"))
        checkEqual(status(GhError(kind: .rateLimit, message: "r")), .unknown("r"))
        checkEqual(status(GhError(kind: .other, message: "o")), .notLoggedIn)
        checkEqual(status(GhError(kind: .other, message: "o"), authOK: true), .unknown("o"))
    }),
    ("ghStatusProblem", {
        checkEqual(GhStatus.missing("gh CLI not found").problem, "gh CLI not found")
        checkEqual(GhStatus.notLoggedIn.problem, "gh is not logged in: run gh auth login")
        checkEqual(GhStatus.loggedIn("octocat").problem, nil)
        checkEqual(GhStatus.unknown("offline").problem, nil)
    }),
    ("validRepoName", {
        for good in ["acme/api", "a.b/c_d-e", ".github/.github", "a/b-.."] {
            check(validRepoName(good), "rejected \(good)")
        }
        for bad in ["", "acme", "a/b/c", "-a/b", "a/-b", "./b", "../b", "a/.", "a/..",
                    "a b/c", "a/b\n", "\u{e9}/b", "/b", "a/"] {
            check(!validRepoName(bad), "accepted \(bad.debugDescription)")
        }
    }),
    ("missingGhIsMissingKind", {
        withTempDir { dir in
            checkEqual(kind { _ = try ghRunner(dir).run(["auth", "status"]) }, .missing)
            do {
                _ = try ghRunner(dir).run(["auth", "status"])
            } catch {
                let message = (error as? GhError)?.message ?? ""
                check(message.hasPrefix("gh CLI not found (looked in: "), message)
                check(message.contains(dir.path), message)
            }
            let repeated = ProcessGhRunner(extraPath: ["/nonexistent", dir.path],
                                           environment: ["PATH": "\(dir.path):\(dir.path)"])
            do {
                _ = try repeated.run(["auth", "status"])
            } catch {
                checkEqual((error as? GhError)?.message,
                           "gh CLI not found (looked in: \(dir.path), /nonexistent)")
            }
        }
    }),
    ("processRunnerPassesArgsAndPath", {
        withFakeGh(#"printf '%s\n' "$@" "$PATH""#) { dir in
            let runner = ProcessGhRunner(extraPath: ["/opt/extra"], environment: ["PATH": dir.path])
            checkEqual(try runner.run(["api", "a b"]), "api\na b\n\(dir.path):/opt/extra\n")
        }
    }),
    ("processRunnerNonzeroExitClassified", {
        withFakeGh("echo 'gh: Not Found (HTTP 404)' >&2; exit 1") { dir in
            do {
                _ = try ghRunner(dir).run(["x"])
                check(false, "did not throw")
            } catch let error as GhError {
                checkEqual(error, GhError(kind: .notFound, message: "gh: Not Found (HTTP 404)"))
            }
        }
    }),
    ("processRunnerLargeOutput", {
        let script = "/usr/bin/head -c 1000000 /dev/zero; /usr/bin/head -c 1000000 /dev/zero >&2"
        withFakeGh(script) { dir in
            checkEqual(try ghRunner(dir).run([]).utf8.count, 1_000_000)
        }
    }),
    ("processRunnerTimeoutIsNetwork", {
        withFakeGh("exec /bin/sleep 20") { dir in
            let start = Date()
            checkEqual(kind { _ = try ghRunner(dir, timeout: 0.5).run([]) }, .network)
            check(Date().timeIntervalSince(start) < 5, "timeout not enforced")
        }
        // A grandchild that keeps the pipes open must not extend the timeout.
        withFakeGh("/bin/sleep 8") { dir in
            let start = Date()
            checkEqual(kind { _ = try ghRunner(dir, timeout: 0.5).run([]) }, .network)
            check(Date().timeIntervalSince(start) < 5, "blocked on the open pipe")
        }
    }),
    ("liveLatestRun", liveLatestRun),
]
