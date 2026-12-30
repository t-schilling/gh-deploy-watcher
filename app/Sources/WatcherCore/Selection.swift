import Foundation

private let prdWords: Set<String> = ["prd", "prod", "production"]
private let devWords: Set<String> = ["dev", "development", "stg", "staging", "qa"]
private let skipNames: Set<String> = ["codeql", "dependabot updates"]
private let toRegex = try! NSRegularExpression(pattern: #"\bto\s+(.+)$"#, options: .caseInsensitive)

public struct WorkflowInfo: Equatable {
    public var name: String
    public var path: String
    public var state: String

    public init(name: String, path: String, state: String) {
        self.name = name
        self.path = path
        self.state = state
    }
}

/// Make untrusted text safe to print and store: no control/format chars or '|'.
public func clean(_ s: String) -> String {
    let kept = s.unicodeScalars.filter { scalar in
        switch scalar.properties.generalCategory {
        case .control, .format, .surrogate, .privateUse, .unassigned: return false
        default: return scalar != "|"
        }
    }
    return kept.split(whereSeparator: { $0.properties.isWhitespace })
        .map { String(String.UnicodeScalarView($0)) }
        .joined(separator: " ")
}

private func isAlphanumeric(_ scalar: Unicode.Scalar) -> Bool {
    scalar.properties.isAlphabetic || scalar.properties.numericType != nil
}

private func stripLeading(_ name: String) -> String {
    String(String.UnicodeScalarView(name.unicodeScalars.drop(while: { !isAlphanumeric($0) })))
}

public func suggest(_ w: WorkflowInfo) -> (Env, String) {
    let name = stripLeading(clean(w.name))
    let file = (w.path as NSString).lastPathComponent
    let stem = clean((file as NSString).deletingPathExtension)
    let prefix = String(name.unicodeScalars.prefix(while: { $0.isASCII && isAlphanumeric($0) }))
    let first = prefix.lowercased()
    let env: Env
    if prdWords.contains(first) {
        env = .prd
    } else if devWords.contains(first) {
        env = .dev
    } else {
        return (.dev, name.isEmpty ? stem : name)
    }
    let separators: Set<Unicode.Scalar> = [" ", ":", "-", "\u{2013}", "\u{2014}"]
    let rest = String(String.UnicodeScalarView(
        name.unicodeScalars.dropFirst(prefix.unicodeScalars.count).drop(while: separators.contains)))
    var tail = rest
    if let match = toRegex.firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)),
       let target = Range(match.range(at: 1), in: rest) {
        tail = String(rest[target])
    }
    tail = tail.trimmingCharacters(in: .whitespacesAndNewlines)
    return (env, tail.isEmpty ? prefix : "\(prefix) \u{00b7} \(tail)")
}

/// `suggest`, but PRD whenever a production word appears anywhere in the name or file stem, so a
/// re-run of such a workflow is confirmed. `suggest` itself stays as the plugin has it.
public func suggestForSettings(_ w: WorkflowInfo) -> (Env, String) {
    let (env, label) = suggest(w)
    let stem = ((w.path as NSString).lastPathComponent as NSString).deletingPathExtension
    let tokens = "\(clean(w.name)) \(clean(stem))".lowercased().unicodeScalars
        .split(whereSeparator: { !isAlphanumeric($0) })
    let production = tokens.contains { prdWords.contains(String($0)) }
    return (production ? .prd : env, label)
}

public func preselect(_ ws: [WorkflowInfo]) -> [WorkflowInfo] {
    ws.filter { w in
        let text = "\(w.name) \(w.path)".lowercased()
        guard w.state == "active", text.contains("deploy"), !text.contains("-old") else { return false }
        return !skipNames.contains(w.name.lowercased())
    }
}
