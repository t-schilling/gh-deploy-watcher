import Foundation
import WatcherCore

private let run = Run(id: 7, status: "completed", conclusion: "failure", createdAt: "2026-01-01T00:00:00Z",
                      title: "t", url: "https://example.com/r/7", branch: "main", attempt: 2)

private let full = AppState(polling: true, filter: .prd, interval: 120, collapsed: ["acme/api"],
                            notified: ["7:2"], seen: ["acme/api/d.yml"],
                            last: ["a": .run(run), "b": Entry.none, "c": .error("boom")],
                            lastPoll: 1_234.5)

private func load(_ text: String) -> AppState {
    var result = AppState()
    withTempDir { dir in
        let path = dir.appendingPathComponent("app-state.json")
        try Data(text.utf8).write(to: path)
        result = loadAppState(at: path)
    }
    return result
}

let appStateSuites: [(String, () -> Void)] = [
    ("appStateDefaults", {
        let state = AppState()
        checkEqual(state.polling, false)
        checkEqual(state.filter, .both)
        checkEqual(state.interval, 60)
        checkEqual(state.collapsed + state.notified + state.seen, [])
        checkEqual(state.last, [:])
        checkEqual(state.lastPoll, nil)
    }),
    ("appStateCorruptGivesDefault", {
        for text in ["", "{not json", "[]", "5", "null"] {
            checkEqual(load(text), AppState())
        }
        withTempDir { dir in
            checkEqual(loadAppState(at: dir.appendingPathComponent("missing.json")), AppState())
            checkEqual(loadAppState(at: dir), AppState())
        }
    }),
    ("appStateBadFieldsKeepTheRest", {
        let state = load(#"{"polling":true,"filter":"qa","interval":"x","notified":["1:1"],"#
            + #""last":{"a":{"bogus":{}},"b":{"error":{"_0":"boom"}}},"later":1}"#)
        var expected = AppState()
        expected.polling = true
        expected.notified = ["1:1"]
        expected.last = ["b": .error("boom")]
        checkEqual(state, expected)
    }),
    ("appStateIntervalMinimum", {
        checkEqual(load(#"{"interval":1}"#).interval, 60)
        checkEqual(load(#"{"interval":300}"#).interval, 300)
    }),
    ("appStateRoundTrip", {
        withTempDir { dir in
            let path = dir.appendingPathComponent("sub/app-state.json")
            try saveAppState(full, at: path)
            checkEqual(loadAppState(at: path), full)
            let mode = try FileManager.default.attributesOfItem(atPath: path.path)[.posixPermissions] as? Int
            checkEqual(mode, 0o600)
            checkEqual(listDir(path.deletingLastPathComponent()), ["app-state.json"])
        }
    }),
]
