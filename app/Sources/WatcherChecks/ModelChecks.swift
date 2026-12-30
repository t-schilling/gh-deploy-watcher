import Foundation
import WatcherCore

private func mk(id: Int = 1, status: String = "completed", conclusion: String? = "success",
                createdAt: String = "2026-01-01T00:00:00Z", attempt: Int = 1) -> Run {
    Run(id: id, status: status, conclusion: conclusion, createdAt: createdAt, title: "t",
        url: "https://example.com/r/1", branch: "main", attempt: attempt)
}

private func roundtrip(_ r: Run) -> Run? {
    guard let data = try? JSONEncoder().encode(r) else { return nil }
    return try? JSONDecoder().decode(Run.self, from: data)
}

private func decodeRun(attempt: String?) -> Run? {
    let extra = attempt.map { ",\"attempt\":\($0)" } ?? ""
    let json = "{\"id\":1,\"status\":\"completed\",\"conclusion\":\"failure\",\"createdAt\":\"c\","
        + "\"title\":\"t\",\"url\":\"u\",\"branch\":\"main\"\(extra)}"
    return try? JSONDecoder().decode(Run.self, from: Data(json.utf8))
}

private let currentFailures: [String: Run] = [
    "a/b/x.yml": mk(id: 1, conclusion: "failure"),
    "a/b/y.yml": mk(id: 2),
    "a/b/z.yml": mk(id: 3, conclusion: "timed_out"),
]

private let now = ISO8601DateFormatter().date(from: "2026-01-10T12:00:00Z")!

private func age(_ secondsAgo: TimeInterval) -> String {
    ageText(ISO8601DateFormatter().string(from: now.addingTimeInterval(-secondsAgo)), now: now)
}

private func state(_ items: [(Env, RunClass?)], polling: Bool = true, error: String? = nil) -> OverallState {
    overallState(items, polling: polling, error: error)
}

let modelSuites: [(String, () -> Void)] = [
    ("ClassifyTests.test_none", {
        checkEqual(classify(nil), RunClass.none)
    }),
    ("ClassifyTests.test_running", {
        checkEqual(classify(mk(status: "in_progress", conclusion: nil)), .running)
        checkEqual(classify(mk(status: "queued", conclusion: nil)), .running)
    }),
    ("ClassifyTests.test_success", {
        checkEqual(classify(mk()), .success)
    }),
    ("ClassifyTests.test_failed", {
        for c in ["failure", "timed_out", "startup_failure"] {
            checkEqual(classify(mk(conclusion: c)), .failed)
        }
    }),
    ("ClassifyTests.test_cancelled_skipped", {
        checkEqual(classify(mk(conclusion: "cancelled")), .cancelled)
        checkEqual(classify(mk(conclusion: "skipped")), .skipped)
    }),
    ("ClassifyTests.test_unknown", {
        checkEqual(classify(mk(conclusion: "weird")), .unknown)
        checkEqual(classify(mk(conclusion: nil)), .unknown)
    }),
    ("RunTests.test_roundtrip", {
        let r = mk(id: 5)
        checkEqual(roundtrip(r), r)
    }),
    ("EnvVisibleTests.test_visibility", {
        check(envVisible(.dev, .both), "dev/both")
        check(envVisible(.prd, .both), "prd/both")
        check(envVisible(.prd, .prd), "prd/prd")
        check(!envVisible(.dev, .prd), "dev/prd")
        check(!envVisible(.prd, .dev), "prd/dev")
        check(envVisible(.dev, .dev), "dev/dev")
    }),
    ("OverallStateTests.test_empty_ok", {
        checkEqual(state([]), .ok)
    }),
    ("OverallStateTests.test_paused_beats_all", {
        checkEqual(state([(.prd, .failed)], polling: false, error: "boom"), .paused)
    }),
    ("OverallStateTests.test_error_beats_failed", {
        checkEqual(state([(.prd, .failed)], error: "boom"), .error)
    }),
    ("OverallStateTests.test_workflow_error_never_green_or_yellow", {
        checkEqual(state([(.prd, nil), (.dev, .success)]), .error)
        checkEqual(state([(.prd, nil), (.dev, .running)]), .error)
    }),
    ("OverallStateTests.test_known_failure_beats_workflow_error", {
        checkEqual(state([(.prd, nil), (.dev, .failed)]), .devFailed)
        checkEqual(state([(.prd, .failed), (.dev, nil)]), .prdFailed)
    }),
    ("OverallStateTests.test_global_error_and_paused_beat_workflow_error", {
        checkEqual(state([(.prd, nil)], polling: false), .paused)
    }),
    ("OverallStateTests.test_prd_beats_dev", {
        checkEqual(state([(.dev, .failed), (.prd, .failed)]), .prdFailed)
    }),
    ("OverallStateTests.test_dev_failed_beats_running", {
        checkEqual(state([(.dev, .failed), (.prd, .running)]), .devFailed)
    }),
    ("OverallStateTests.test_running", {
        checkEqual(state([(.prd, .running)]), .running)
    }),
    ("OverallStateTests.test_cancelled_skipped_not_red", {
        checkEqual(state([(.prd, .cancelled), (.dev, .skipped), (.dev, RunClass.none), (.prd, .unknown)]), .ok)
    }),
    ("NewFailuresTests.test_dedup", {
        checkEqual(newFailures(currentFailures, notified: ["1:1"], baseline: false), ["a/b/z.yml"])
    }),
    ("NewFailuresTests.test_all", {
        checkEqual(newFailures(currentFailures, notified: [], baseline: false), ["a/b/x.yml", "a/b/z.yml"])
    }),
    ("NewFailuresTests.test_attempt_is_part_of_the_key", {
        let cur = ["a/b/x.yml": mk(conclusion: "failure", attempt: 2)]
        checkEqual(newFailures(cur, notified: ["1:1"], baseline: false), ["a/b/x.yml"])
        checkEqual(newFailures(cur, notified: ["1:2"], baseline: false), [])
    }),
    ("NewFailuresTests.test_run_attempt_roundtrip_and_legacy", {
        checkEqual(roundtrip(mk(conclusion: "failure", attempt: 3))?.attempt, 3)
        checkEqual(decodeRun(attempt: nil)?.attempt, 1)
        checkEqual(decodeRun(attempt: "\"x\"")?.attempt, 1)
        checkEqual(decodeRun(attempt: "0")?.attempt, 1)
    }),
    ("NewFailuresTests.test_baseline", {
        checkEqual(newFailures(currentFailures, notified: [], baseline: true), [])
    }),
    ("AgeTextTests.test_units", {
        checkEqual(age(45), "45s")
        checkEqual(age(12 * 60), "12m")
        checkEqual(age(3 * 3600), "3h")
        checkEqual(age(2 * 86400), "2d")
    }),
    ("AgeTextTests.test_future_clamped", {
        checkEqual(age(-30), "0s")
    }),
    ("ageTextFutureIsZero", {
        checkEqual(age(-3600), "0s")
    }),
    ("RunRefTests.test_merge", {
        checkEqual(runRef("Merge pull request #2183 from acme/branch"), "#2183")
    }),
    ("RunRefTests.test_pr", {
        checkEqual(runRef("PR #2183"), "#2183")
    }),
    ("RunRefTests.test_fallback", {
        checkEqual(runRef("short title"), "short title")
        checkEqual(runRef(String(repeating: "x", count: 50)), String(repeating: "x", count: 30))
    }),
    ("runRefTruncates", {
        let title = "abcdefghijklmnopqrstuvwxyz0123456789ABCDEFGHIJKLMN"
        checkEqual(title.count, 50)
        checkEqual(runRef(title), "abcdefghijklmnopqrstuvwxyz0123")
        checkEqual(runRef("Merge pull request #13 from acme/fix"), "#13")
    }),
    ("WorkflowKeyTests.test_key", {
        checkEqual(workflowKey(repo: "acme/api", file: "deploy.yml"), "acme/api/deploy.yml")
    }),
    ("parseAttempt", {
        checkEqual(parseAttempt(3), 3)
        for v: Any? in [nil, 0, -2, true, 2.0, "3", NSNull()] {
            checkEqual(parseAttempt(v), 1)
        }
        let json = try? JSONSerialization.jsonObject(with: Data("[4,true,2.5]".utf8)) as? [Any]
        checkEqual((json ?? []).map { parseAttempt($0) }, [4, 1, 1])
    }),
]
