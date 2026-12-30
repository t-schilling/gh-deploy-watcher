import Foundation

public struct Workflow: Equatable {
    public var file: String
    public var env: Env
    public var label: String

    public init(file: String, env: Env, label: String) {
        self.file = file
        self.env = env
        self.label = label
    }
}

public struct RepoConfig: Equatable {
    public var repo: String
    public var workflows: [Workflow]

    public init(repo: String, workflows: [Workflow]) {
        self.repo = repo
        self.workflows = workflows
    }
}

public struct Config: Equatable {
    public var repos: [RepoConfig]

    public init(repos: [RepoConfig] = []) {
        self.repos = repos
    }
}

/// The config file is unreadable or invalid. `message` is shown to the user.
public struct ConfigError: Error, Equatable {
    public var message: String

    public init(message: String) {
        self.message = message
    }
}

private func fail(_ message: String) -> ConfigError {
    ConfigError(message: message)
}

public func configDir(env: [String: String] = ProcessInfo.processInfo.environment) -> URL {
    if let override = env["GH_DEPLOY_WATCHER_HOME"], !override.isEmpty {
        return URL(fileURLWithPath: override, isDirectory: true)
    }
    let home = env["HOME"] ?? NSHomeDirectory()
    return URL(fileURLWithPath: home, isDirectory: true)
        .appendingPathComponent(".config/gh-deploy-watcher", isDirectory: true)
}

/// `owner/name`, with no `.` or `..` segment and no segment that looks like a flag.
private func validConfigRepo(_ name: String) -> Bool {
    let segments = name.unicodeScalars.split(separator: "/", omittingEmptySubsequences: false)
    return segments.count == 2 && segments.allSatisfy { segment in
        let text = String(segment)
        return !text.isEmpty && text != "." && text != ".." && segment.first != "-"
            && segment.allSatisfy { $0.isASCII && ($0.properties.isAlphabetic
                || $0.properties.numericType != nil || "_.-".unicodeScalars.contains($0)) }
    }
}

/// A plain `.yml`/`.yaml` basename that needs no cleaning and cannot be read as a flag.
public func validWorkflowFile(_ f: String) -> Bool {
    !f.unicodeScalars.contains("/") && clean(f) == f
        && f.unicodeScalars.first != "-" && f.unicodeScalars.first != "."
        && (f.hasSuffix(".yml") || f.hasSuffix(".yaml"))
}

/// How a rejected value appears in a message: quoted strings, `None` for null (the format the
/// original Python tool used), otherwise JSON.
private func describe(_ value: Any?) -> String {
    guard let value, !(value is NSNull) else { return "None" }
    if let text = value as? String { return "'\(text)'" }
    let options: JSONSerialization.WritingOptions = [.fragmentsAllowed, .sortedKeys, .withoutEscapingSlashes]
    guard let data = try? JSONSerialization.data(withJSONObject: value, options: options) else {
        return "\(value)"
    }
    return String(decoding: data, as: UTF8.self)
}

public func parseConfig(_ json: Any) throws -> Config {
    let shape = "config must be an object with a 'repos' list"
    guard let root = json as? [String: Any] else { throw fail(shape) }
    guard let rawRepos = (root["repos"] ?? [Any]()) as? [Any] else { throw fail(shape) }
    var seen: Set<[String]> = []
    let repos = try rawRepos.map { raw -> RepoConfig in
        guard let entry = raw as? [String: Any] else { throw fail("each entry in 'repos' must be an object") }
        guard let repo = entry["repo"] as? String, validConfigRepo(repo) else {
            throw fail("invalid repo \(describe(entry["repo"])): expected 'owner/name'")
        }
        guard let rawWorkflows = (entry["workflows"] ?? [Any]()) as? [Any] else {
            throw fail("'workflows' for \(repo) must be a list")
        }
        let workflows = try rawWorkflows.map { raw -> Workflow in
            let workflow = try parseWorkflow(raw, repo: repo)
            guard seen.insert([repo, workflow.file]).inserted else {
                throw fail("duplicate workflow \(workflow.file) in \(repo)")
            }
            return workflow
        }
        return RepoConfig(repo: repo, workflows: workflows)
    }
    return Config(repos: repos)
}

private func parseWorkflow(_ raw: Any, repo: String) throws -> Workflow {
    guard let entry = raw as? [String: Any] else { throw fail("each workflow in \(repo) must be an object") }
    guard let file = entry["file"] as? String,
          !file.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        throw fail("workflow in \(repo) needs a non-empty 'file'")
    }
    guard let env = (entry["env"] as? String).flatMap(Env.init(rawValue:)) else {
        throw fail("invalid env \(describe(entry["env"])) for \(repo)/\(file): expected one of prd, dev")
    }
    guard let label = (entry["label"] ?? file) as? String else {
        throw fail("label for \(repo)/\(file) must be a string")
    }
    return Workflow(file: file, env: env, label: label)
}

/// The JSON object stored in `config.json`.
private func jsonObject(_ c: Config) -> [String: Any] {
    let repos: [[String: Any]] = c.repos.map { repo in
        ["repo": repo.repo,
         "workflows": repo.workflows.map { ["file": $0.file, "env": $0.env.rawValue, "label": $0.label] }]
    }
    return ["repos": repos]
}

/// Throws the `ConfigError` that loading `c` back from disk would.
public func validateConfig(_ c: Config) throws {
    _ = try parseConfig(jsonObject(c))
}

/// A missing file gives an empty config.
public func loadConfig(at url: URL) throws -> Config {
    let data: Data
    do {
        data = try Data(contentsOf: url)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
        return Config()
    } catch {
        throw fail("cannot read \(url.path): \(error.localizedDescription)")
    }
    guard let text = String(data: data, encoding: .utf8) else {
        throw fail("\(url.path) is not valid UTF-8 text")
    }
    let json: Any
    do {
        json = try JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)
    } catch {
        let detail = (error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String
        throw fail("\(url.path) is not valid JSON: \(detail ?? error.localizedDescription)")
    }
    return try parseConfig(json)
}

public func saveConfig(_ c: Config, at url: URL) throws {
    try validateConfig(c)
    var data = try JSONSerialization.data(withJSONObject: jsonObject(c),
                                          options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    data.append(UInt8(ascii: "\n"))
    try writeAtomically(data, to: url)
}
