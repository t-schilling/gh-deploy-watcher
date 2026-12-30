import Foundation

private let failedConclusions: Set<String> = ["failure", "timed_out", "startup_failure"]
private let prRegex = try! NSRegularExpression(pattern: #"(?:pull request|PR)\s*#(\d+)"#,
                                               options: .caseInsensitive)
private let refMax = 30

/// A positive integer (not a boolean or a float), otherwise 1.
public func parseAttempt(_ v: Any?) -> Int {
    guard let number = v as? NSNumber,
          CFGetTypeID(number) != CFBooleanGetTypeID(),
          !CFNumberIsFloatType(number),
          let value = number as? Int, value > 0
    else { return 1 }
    return value
}

public struct Run: Codable, Equatable, Sendable {
    public var id: Int
    public var status: String
    public var conclusion: String?
    public var createdAt: String
    public var title: String
    public var url: String
    public var branch: String
    public var attempt: Int

    public var notifyKey: String { "\(id):\(attempt)" }

    public init(id: Int, status: String, conclusion: String?, createdAt: String, title: String,
                url: String, branch: String, attempt: Int = 1) {
        self.id = id
        self.status = status
        self.conclusion = conclusion
        self.createdAt = createdAt
        self.title = title
        self.url = url
        self.branch = branch
        self.attempt = attempt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        status = try c.decode(String.self, forKey: .status)
        conclusion = try c.decodeIfPresent(String.self, forKey: .conclusion)
        createdAt = try c.decode(String.self, forKey: .createdAt)
        title = try c.decode(String.self, forKey: .title)
        url = try c.decode(String.self, forKey: .url)
        branch = try c.decode(String.self, forKey: .branch)
        attempt = parseAttempt(try? c.decode(Int.self, forKey: .attempt))
    }
}

public enum RunClass: String {
    case none, running, success, failed, cancelled, skipped, unknown
}

public func classify(_ run: Run?) -> RunClass {
    guard let run else { return RunClass.none }
    if run.status != "completed" { return .running }
    guard let conclusion = run.conclusion else { return .unknown }
    if conclusion == "success" { return .success }
    if failedConclusions.contains(conclusion) { return .failed }
    if conclusion == "cancelled" { return .cancelled }
    if conclusion == "skipped" { return .skipped }
    return .unknown
}

public enum Env: String, Codable, Sendable {
    case prd, dev
}

public enum Filter: String, Codable, CaseIterable {
    case both, prd, dev
}

public func envVisible(_ env: Env, _ filter: Filter) -> Bool {
    filter == .both || env.rawValue == filter.rawValue
}

public enum OverallState {
    case paused, error, prdFailed, devFailed, running, ok
}

/// `nil` as a class marks a workflow whose fetch failed.
public func overallState(_ items: [(Env, RunClass?)], polling: Bool, error: String?) -> OverallState {
    if !polling { return .paused }
    if let error, !error.isEmpty { return .error }
    if items.contains(where: { $0.0 == .prd && $0.1 == .failed }) { return .prdFailed }
    if items.contains(where: { $0.0 == .dev && $0.1 == .failed }) { return .devFailed }
    if items.contains(where: { $0.1 == nil }) { return .error }
    if items.contains(where: { $0.1 == .running }) { return .running }
    return .ok
}

/// Workflow keys, sorted, whose current run failed and has not been notified yet.
public func newFailures(_ current: [String: Run], notified: Set<String>, baseline: Bool) -> [String] {
    if baseline { return [] }
    return current
        .filter { classify($0.value) == .failed && !notified.contains($0.value.notifyKey) }
        .keys.sorted()
}

private func parseDate(_ text: String) -> Date? {
    let formatter = ISO8601DateFormatter()
    for candidate in [text, text + "Z"] {
        for options: ISO8601DateFormatter.Options in [.withInternetDateTime,
                                                      [.withInternetDateTime, .withFractionalSeconds]] {
            formatter.formatOptions = options
            if let date = formatter.date(from: candidate) { return date }
        }
    }
    return nil
}

/// Age of a run as `45s`, `12m`, `3h` or `2d`; `?` if the timestamp cannot be read.
public func ageText(_ createdAt: String, now: Date) -> String {
    guard let created = parseDate(createdAt) else { return "?" }
    let secs = max(0, Int(now.timeIntervalSince(created)))
    if secs < 60 { return "\(secs)s" }
    if secs < 3600 { return "\(secs / 60)m" }
    if secs < 86400 { return "\(secs / 3600)h" }
    return "\(secs / 86400)d"
}

public func runRef(_ title: String) -> String {
    let whole = NSRange(title.startIndex..., in: title)
    if let match = prRegex.firstMatch(in: title, range: whole),
       let number = Range(match.range(at: 1), in: title) {
        return "#" + title[number]
    }
    return String(String.UnicodeScalarView(title.unicodeScalars.prefix(refMax)))
}

/// What the production re-run alert says about the run, so an old cached failure is recognisable.
public func rerunDetail(label: String, run: Run, now: Date) -> String {
    "\(clean(label)) \u{b7} run from \(ageText(run.createdAt, now: now)) ago \u{b7} \(runRef(run.title))"
}

public func workflowKey(repo: String, file: String) -> String {
    "\(repo)/\(file)"
}
