import Foundation
import WatcherCore

/// Runs `body` with a fresh directory that is removed afterwards.
func withTempDir(_ body: (URL) throws -> Void) {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("watcher-checks-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    do {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try body(dir)
    } catch {
        check(false, "unexpected error: \(error)")
    }
}

func listDir(_ dir: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
}

private func errorMessage(_ body: () throws -> Void) -> String? {
    do {
        try body()
        return nil
    } catch let error as ConfigError {
        return error.message
    } catch {
        return "not a ConfigError: \(error)"
    }
}

private func parseError(_ json: String) -> String? {
    errorMessage {
        let value = try JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed)
        _ = try parseConfig(value)
    }
}

private func cfg(env: String = "prd", repo: String = "acme/api", extra: [[String: Any]] = []) -> [String: Any] {
    let first: [String: Any] = ["file": "deploy.yaml", "env": env, "label": "PRD"]
    return ["repos": [["repo": repo, "workflows": [first] + extra] as [String: Any]]]
}

private func write(_ json: Any, to url: URL) throws {
    try JSONSerialization.data(withJSONObject: json).write(to: url)
}

private let sample = Config(repos: [RepoConfig(repo: "acme/api", workflows: [
    Workflow(file: "deploy-prd-eu.yaml", env: .prd, label: "PRD · EU"),
    Workflow(file: "deploy-dev-eu.yaml", env: .dev, label: "DEV · EU"),
])])

let configSuites: [(String, () -> Void)] = [
    ("ConfigTests.test_utf8_encoding_used_for_read_and_write", {
        withTempDir { dir in
            let path = dir.appendingPathComponent("config.json")
            try saveConfig(sample, at: path)
            let text = String(data: try Data(contentsOf: path), encoding: .utf8) ?? ""
            check(text.contains("PRD · EU"), "label not stored as UTF-8: \(text)")
            check(text.hasSuffix("}\n"), "no trailing newline")
        }
    }),
    ("ConfigTests.test_missing_file_gives_empty_config", {
        withTempDir { dir in
            checkEqual(try loadConfig(at: dir.appendingPathComponent("config.json")), Config(repos: []))
        }
    }),
    ("ConfigTests.test_roundtrip_save_load", {
        withTempDir { dir in
            let path = dir.appendingPathComponent("config.json")
            try saveConfig(sample, at: path)
            checkEqual(try loadConfig(at: path), sample)
        }
    }),
    ("ConfigTests.test_invalid_env_raises", {
        withTempDir { dir in
            let path = dir.appendingPathComponent("config.json")
            try write(cfg(env: "stg"), to: path)
            checkEqual(errorMessage { _ = try loadConfig(at: path) },
                       "invalid env 'stg' for acme/api/deploy.yaml: expected one of prd, dev")
        }
    }),
    ("ConfigTests.test_bad_repo_name_raises", {
        withTempDir { dir in
            let path = dir.appendingPathComponent("config.json")
            try write(cfg(repo: "acme"), to: path)
            checkEqual(errorMessage { _ = try loadConfig(at: path) },
                       "invalid repo 'acme': expected 'owner/name'")
        }
    }),
    ("ConfigTests.test_duplicate_workflow_raises", {
        withTempDir { dir in
            let path = dir.appendingPathComponent("config.json")
            try write(cfg(extra: [["file": "deploy.yaml", "env": "dev", "label": "x"]]), to: path)
            checkEqual(errorMessage { _ = try loadConfig(at: path) },
                       "duplicate workflow deploy.yaml in acme/api")
        }
    }),
    ("ConfigTests.test_corrupt_json_raises_config_error", {
        withTempDir { dir in
            let path = dir.appendingPathComponent("config.json")
            try Data("{not json".utf8).write(to: path)
            let message = errorMessage { _ = try loadConfig(at: path) } ?? "no error"
            check(message.hasPrefix("\(path.path) is not valid JSON: "), message)
        }
    }),
    ("ParseConfigTests.test_parse_config_valid", {
        do {
            let parsed = try parseConfig(cfg())
            checkEqual(parsed.repos.first?.workflows.first,
                       Workflow(file: "deploy.yaml", env: .prd, label: "PRD"))
        } catch {
            check(false, "\(error)")
        }
    }),
    ("ParseConfigTests.test_parse_config_rejects_bad_shapes", {
        for bad: Any in [[Any](), ["repos": "x"], cfg(env: "qa"), cfg(repo: "acme")] {
            check(errorMessage { _ = try parseConfig(bad) } != nil, "accepted \(bad)")
        }
    }),
    ("ParseConfigTests.defaults", {
        do {
            checkEqual(try parseConfig([String: Any]()), Config(repos: []))
            checkEqual(try parseConfig(["repos": [["repo": "a/b"]]]),
                       Config(repos: [RepoConfig(repo: "a/b", workflows: [])]))
            let noLabel = try parseConfig(["repos": [["repo": "a/b",
                                                      "workflows": [["file": "d.yml", "env": "dev"]]]]])
            checkEqual(noLabel.repos.first?.workflows.first?.label, "d.yml")
        } catch {
            check(false, "\(error)")
        }
    }),
    ("ValidRepoNameTests.test_valid", {
        for name in ["acme/api", "a.b/c_d-e", "acme/.github"] {
            check(errorMessage { _ = try parseConfig(cfg(repo: name)) } == nil, name)
        }
    }),
    ("ValidRepoNameTests.test_invalid", {
        for name in ["acme", "", "/api", "acme/", "-x/api", "acme/-y", "./api", "acme/..", "../api",
                     "acme/api\n", "acme/a b", "a/b/c", "acme/\u{202e}api"] {
            checkEqual(errorMessage { _ = try parseConfig(cfg(repo: name)) },
                       "invalid repo '\(name)': expected 'owner/name'")
        }
    }),
    ("invalidConfigMessages", {
        let shape = "config must be an object with a 'repos' list"
        let cases: [(String, String)] = [
            ("[]", shape),
            ("5", shape),
            (#"{"repos":"x"}"#, shape),
            (#"{"repos":null}"#, shape),
            (#"{"repos":[1]}"#, "each entry in 'repos' must be an object"),
            (#"{"repos":[{}]}"#, "invalid repo None: expected 'owner/name'"),
            (#"{"repos":[{"repo":null}]}"#, "invalid repo None: expected 'owner/name'"),
            (#"{"repos":[{"repo":7}]}"#, "invalid repo 7: expected 'owner/name'"),
            (#"{"repos":[{"repo":true}]}"#, "invalid repo true: expected 'owner/name'"),
            (#"{"repos":[{"repo":["a/b"]}]}"#, #"invalid repo ["a/b"]: expected 'owner/name'"#),
            (#"{"repos":[{"repo":"a/b","workflows":{}}]}"#, "'workflows' for a/b must be a list"),
            (#"{"repos":[{"repo":"a/b","workflows":["x"]}]}"#, "each workflow in a/b must be an object"),
            (#"{"repos":[{"repo":"a/b","workflows":[{"env":"prd"}]}]}"#,
             "workflow in a/b needs a non-empty 'file'"),
            (#"{"repos":[{"repo":"a/b","workflows":[{"file":"  ","env":"prd"}]}]}"#,
             "workflow in a/b needs a non-empty 'file'"),
            (#"{"repos":[{"repo":"a/b","workflows":[{"file":"d.yml"}]}]}"#,
             "invalid env None for a/b/d.yml: expected one of prd, dev"),
            (#"{"repos":[{"repo":"a/b","workflows":[{"file":"d.yml","env":2}]}]}"#,
             "invalid env 2 for a/b/d.yml: expected one of prd, dev"),
            (#"{"repos":[{"repo":"a/b","workflows":[{"file":"d.yml","env":"prd","label":null}]}]}"#,
             "label for a/b/d.yml must be a string"),
            (#"{"repos":[{"repo":"a/b","workflows":[{"file":"d.yml","env":"prd"}]},"#
                + #"{"repo":"a/b","workflows":[{"file":"d.yml","env":"dev"}]}]}"#,
             "duplicate workflow d.yml in a/b"),
        ]
        for (json, message) in cases {
            checkEqual(parseError(json), message)
        }
    }),
    ("unreadableConfigMessages", {
        withTempDir { dir in
            let binary = dir.appendingPathComponent("config.json")
            try Data([0xff, 0xfe, 0x00]).write(to: binary)
            checkEqual(errorMessage { _ = try loadConfig(at: binary) },
                       "\(binary.path) is not valid UTF-8 text")
            let message = errorMessage { _ = try loadConfig(at: dir) } ?? "no error"
            check(message.hasPrefix("cannot read \(dir.path): "), message)
        }
    }),
    ("saveRoundTripAndMode", {
        withTempDir { dir in
            let path = dir.appendingPathComponent("nested/deeper/config.json")
            try saveConfig(sample, at: path)
            checkEqual(try loadConfig(at: path), sample)
            let mode = try FileManager.default.attributesOfItem(atPath: path.path)[.posixPermissions] as? Int
            checkEqual(mode, 0o600)
            let root = try JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any]
            checkEqual(root.map { Array($0.keys) }, ["repos"])
            let repo = (root?["repos"] as? [[String: Any]])?.first
            checkEqual(repo?.keys.sorted(), ["repo", "workflows"])
            let workflow = (repo?["workflows"] as? [[String: Any]])?.first
            checkEqual(workflow?.keys.sorted(), ["env", "file", "label"])
        }
    }),
    ("SaveConfigTempFileTests.test_no_strays", {
        withTempDir { dir in
            let path = dir.appendingPathComponent("config.json")
            try saveConfig(Config(repos: []), at: path)
            try saveConfig(sample, at: path)
            checkEqual(listDir(dir), ["config.json"])
        }
    }),
    ("SaveConfigTempFileTests.test_temp_removed_on_failure", {
        withTempDir { dir in
            // A non-empty directory at the destination makes the rename fail.
            let path = dir.appendingPathComponent("config.json")
            try FileManager.default.createDirectory(at: path.appendingPathComponent("x"),
                                                    withIntermediateDirectories: true)
            do {
                try saveConfig(Config(repos: []), at: path)
                check(false, "save over a directory succeeded")
            } catch {}
            checkEqual(listDir(dir), ["config.json"])
        }
    }),
    ("saveRejectsInvalidDraft", {
        withTempDir { dir in
            let path = dir.appendingPathComponent("config.json")
            try saveConfig(sample, at: path)
            let before = try Data(contentsOf: path)
            let workflow = Workflow(file: "d.yml", env: .dev, label: "x")
            let duplicate = Config(repos: [RepoConfig(repo: "a/b", workflows: [workflow, workflow])])
            let message = "duplicate workflow d.yml in a/b"
            checkEqual(errorMessage { try validateConfig(duplicate) }, message)
            checkEqual(errorMessage { try saveConfig(duplicate, at: path) }, message)
            checkEqual(try Data(contentsOf: path), before)
            checkEqual(listDir(dir), ["config.json"])
            check(errorMessage { try validateConfig(sample) } == nil, "valid config rejected")
        }
    }),
    ("configDirHonorsEnv", {
        checkEqual(configDir(env: ["GH_DEPLOY_WATCHER_HOME": "/tmp/watcher", "HOME": "/Users/x"]).path,
                   "/tmp/watcher")
        checkEqual(configDir(env: ["HOME": "/Users/x"]).path, "/Users/x/.config/gh-deploy-watcher")
        checkEqual(configDir(env: ["GH_DEPLOY_WATCHER_HOME": "", "HOME": "/Users/x"]).path,
                   "/Users/x/.config/gh-deploy-watcher")
    }),
    ("validWorkflowFileRules", {
        for good in ["deploy.yaml", "deploy.yml", "Deploy PRD.yml"] {
            check(validWorkflowFile(good), good)
        }
        for bad in ["", ".x.yml", "-a.yml", "-\u{301}.yml", "a/b.yml", "a.txt", "a|b.yml",
                    "a\u{202e}.yml", "a  b.yml", " a.yml"] {
            check(!validWorkflowFile(bad), bad.debugDescription)
        }
    }),
]
