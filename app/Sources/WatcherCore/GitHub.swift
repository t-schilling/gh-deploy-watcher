import Foundation

// Thin wrapper around the gh CLI. The only file that runs gh.

public enum GhErrorKind: String {
    case notFound = "not_found"
    case auth
    case rateLimit = "rate_limit"
    case network, missing, other
}

/// A failed gh invocation; `kind` is a coarse error category.
public struct GhError: Error, Equatable {
    public var kind: GhErrorKind
    public var message: String

    public init(kind: GhErrorKind, message: String = "") {
        self.kind = kind
        self.message = message
    }
}

private let networkHints = [
    "could not resolve host", "timeout", "network", "error connecting to",
    "check your internet connection", "no such host", "connection refused", "tls handshake",
]

public func classifyError(_ stderr: String) -> GhErrorKind {
    let low = stderr.lowercased()
    if low.contains("http 404") || low.contains("not found") { return .notFound }
    // A rejected or expired token gives only `gh: Bad credentials (HTTP 401)`.
    if ["gh auth login", "authentication", "bad credentials", "http 401"].contains(where: low.contains) {
        return .auth
    }
    if low.contains("rate limit") { return .rateLimit }
    if networkHints.contains(where: low.contains) { return .network }
    return .other
}

public protocol GhRunner: Sendable {
    /// Runs `gh` with `args` and returns its stdout. Throws `GhError`.
    func run(_ args: [String]) throws -> String
}

/// Collects one pipe on its own thread.
private final class PipeReader: @unchecked Sendable {
    private(set) var data = Data()

    /// `data` is safe to read once `group` has finished.
    init(_ pipe: Pipe, group: DispatchGroup) {
        group.enter()
        Thread.detachNewThread { [self] in
            data = pipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
    }
}

public struct ProcessGhRunner: GhRunner {
    private let searchPath: [String]
    private let timeout: TimeInterval
    private let environment: [String: String]

    public init(extraPath: [String] = ["/opt/homebrew/bin", "/usr/local/bin"],
                timeout: TimeInterval = 30,
                environment: [String: String] = ProcessInfo.processInfo.environment) {
        let inherited = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        searchPath = inherited + extraPath
        self.timeout = timeout
        var environment = environment
        environment["PATH"] = searchPath.joined(separator: ":")
        self.environment = environment
    }

    private func locateGh() -> URL? {
        searchPath.lazy
            .map { URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent("gh") }
            .first { url in
                var isDirectory: ObjCBool = false
                return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
                    && !isDirectory.boolValue
                    && FileManager.default.isExecutableFile(atPath: url.path)
            }
    }

    /// A process for `gh args` with stdin closed, not yet started. Throws if gh is not found.
    func makeProcess(_ args: [String]) throws -> Process {
        guard let gh = locateGh() else {
            var listed: Set<String> = []
            let looked = searchPath.filter { listed.insert($0).inserted }.joined(separator: ", ")
            throw GhError(kind: .missing, message: "gh CLI not found (looked in: \(looked))")
        }
        let process = Process()
        process.executableURL = gh
        process.arguments = args
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        return process
    }

    public func run(_ args: [String]) throws -> String {
        let process = try makeProcess(args)
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        do {
            try process.run()
        } catch {
            throw GhError(kind: .missing, message: "cannot run gh: \(error.localizedDescription)")
        }

        let deadline = DispatchTime.now() + timeout
        let group = DispatchGroup()
        let out = PipeReader(stdout, group: group)
        let err = PipeReader(stderr, group: group)
        let timedOut = GhError(kind: .network, message: "gh timed out after \(Int(timeout))s")
        if exited.wait(timeout: deadline) == .timedOut {
            process.terminate()
            if exited.wait(timeout: .now() + 1) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
            }
            throw timedOut
        }
        // A child of gh can outlive it and keep the pipes open.
        if group.wait(timeout: deadline) == .timedOut { throw timedOut }

        if process.terminationStatus != 0 {
            let message = String(decoding: err.data, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw GhError(kind: classifyError(message), message: message)
        }
        return String(decoding: out.data, as: UTF8.self)
    }
}

private let pathSegmentAllowed = CharacterSet(
    charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

public func latestRunArgs(repo: String, file: String) -> [String] {
    let encoded = file.addingPercentEncoding(withAllowedCharacters: pathSegmentAllowed) ?? file
    return ["api", "repos/\(repo)/actions/workflows/\(encoded)/runs?per_page=1"]
}

private struct ShapeError: Error {
    var detail: String
}

private func field<T>(_ object: [String: Any], _ key: String) throws -> T {
    guard let value = object[key] as? T else { throw ShapeError(detail: "bad or missing '\(key)'") }
    return value
}

private func runID(_ object: [String: Any]) throws -> Int {
    let number: NSNumber = try field(object, "id")
    guard CFGetTypeID(number) != CFBooleanGetTypeID(), let id = number as? Int else {
        throw ShapeError(detail: "bad or missing 'id'")
    }
    return id
}

private func parseLatestRun(_ out: String) throws -> Run? {
    let json = try JSONSerialization.jsonObject(with: Data(out.utf8))
    guard let root = json as? [String: Any] else { throw ShapeError(detail: "not an object") }
    let runs: [Any] = try field(root, "workflow_runs")
    guard let first = runs.first else { return nil }
    guard let run = first as? [String: Any] else { throw ShapeError(detail: "run is not an object") }
    let conclusion = run["conclusion"] as? String
    return Run(
        id: try runID(run),
        status: try field(run, "status"),
        conclusion: conclusion?.isEmpty == false ? conclusion : nil,
        createdAt: try field(run, "created_at"),
        title: clean(try field(run, "display_title")),
        url: try field(run, "html_url"),
        // The REST API sends null for runs that have no branch.
        branch: clean(run["head_branch"] as? String ?? ""),
        attempt: parseAttempt(run["run_attempt"]))
}

/// The most recent run of a workflow, or `nil` if it never ran.
public func latestRun(repo: String, file: String, runner: GhRunner) throws -> Run? {
    let out = try runner.run(latestRunArgs(repo: repo, file: file))
    do {
        return try parseLatestRun(out)
    } catch {
        let detail = (error as? ShapeError)?.detail ?? error.localizedDescription
        throw GhError(kind: .other, message: "unexpected gh output: \(detail)")
    }
}

public func rerunFailedArgs(repo: String, runId: Int) -> [String] {
    ["run", "rerun", String(runId), "--failed", "--repo", repo]
}

public func rerunFailed(repo: String, runId: Int, runner: GhRunner) throws {
    _ = try runner.run(rerunFailedArgs(repo: repo, runId: runId))
}

public func listRepos(runner: GhRunner) throws -> [String] {
    try runner.run([
        "api", "--paginate",
        "user/repos?per_page=100&affiliation=owner,collaborator,organization_member",
        "--jq", ".[].full_name",
    ])
    .split(whereSeparator: \.isNewline)
    .map { $0.trimmingCharacters(in: .whitespaces) }
    .filter { !$0.isEmpty }
}

public func listWorkflows(repo: String, runner: GhRunner) throws -> [WorkflowInfo] {
    let out = try runner.run([
        "api", "--paginate", "repos/\(repo)/actions/workflows",
        "--jq", ".workflows[]|[.name,.path,.state]|@tsv",
    ])
    return try out.split(whereSeparator: \.isNewline)
        .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        .map { line in
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard cols.count == 3 else {
                throw GhError(kind: .other, message: "unexpected workflow line: \(String(line).debugDescription)")
            }
            return WorkflowInfo(name: cols[0], path: cols[1], state: cols[2])
        }
}

public func authOK(runner: GhRunner) -> Bool {
    (try? runner.run(["auth", "status"])) != nil
}

public func currentLogin(runner: GhRunner) throws -> String {
    try runner.run(["api", "user", "--jq", ".login"]).trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Whether `gh` can be used.
public enum GhStatus: Equatable, Sendable {
    case loggedIn(String)
    case notLoggedIn
    case missing(String)
    case unknown(String)

    /// What the user has to fix before anything can be checked; `nil` if nothing is known to be wrong.
    public var problem: String? {
        switch self {
        case .missing(let message): return message
        case .notLoggedIn: return "Not signed in to GitHub"
        case .loggedIn, .unknown: return nil
        }
    }
}

public func ghStatus(runner: GhRunner) -> GhStatus {
    do {
        return .loggedIn(try currentLogin(runner: runner))
    } catch {
        let failure = error as? GhError
        let message = failure?.message ?? error.localizedDescription
        switch failure?.kind {
        case .missing?: return .missing(message)
        case .auth?: return .notLoggedIn
        case .network?, .rateLimit?: return .unknown(message)
        default: return authOK(runner: runner) ? .unknown(message) : .notLoggedIn
        }
    }
}

private let repoNameRegex = try! NSRegularExpression(
    pattern: #"(?!\.{1,2}/)[A-Za-z0-9_.][A-Za-z0-9_.-]*/(?!\.{1,2}\z)[A-Za-z0-9_.][A-Za-z0-9_.-]*"#)

/// An `owner/name` GitHub repo name, matched against the whole string; rejects `.` and `..` parts.
public func validRepoName(_ s: String) -> Bool {
    let whole = NSRange(s.startIndex..., in: s)
    return repoNameRegex.firstMatch(in: s, options: .anchored, range: whole)?.range == whole
}
