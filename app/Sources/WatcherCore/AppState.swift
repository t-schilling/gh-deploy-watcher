import Foundation

/// The last thing fetched for one workflow.
public enum Entry: Codable, Equatable, Sendable {
    case run(Run)
    case none
    case error(String)
}

private let minimumInterval = 60

/// The app's own state (`app-state.json`), apart from what to watch (`config.json`).
public struct AppState: Codable, Equatable {
    public var polling = false
    public var filter: Filter = .both
    public var interval = 60
    public var collapsed: [String] = []
    public var notified: [String] = []
    public var seen: [String] = []
    public var last: [String: Entry] = [:]
    public var lastPoll: Double?
    /// When polling runs on its own.
    public var schedule = Schedule()

    public init(polling: Bool = false, filter: Filter = .both, interval: Int = 60,
                collapsed: [String] = [], notified: [String] = [], seen: [String] = [],
                last: [String: Entry] = [:], lastPoll: Double? = nil, schedule: Schedule = Schedule()) {
        self.polling = polling
        self.filter = filter
        self.interval = interval
        self.collapsed = collapsed
        self.notified = notified
        self.seen = seen
        self.last = last
        self.lastPoll = lastPoll
        self.schedule = schedule
    }

    /// A missing or unreadable field keeps its default, so one bad value never discards the rest
    /// (above all `notified`, which stops failures from being announced twice).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys) -> T? {
            try? c.decode(T.self, forKey: key)
        }
        polling = read(.polling) ?? polling
        filter = read(.filter) ?? filter
        interval = max(minimumInterval, read(.interval) ?? interval)
        collapsed = read(.collapsed) ?? collapsed
        notified = read(.notified) ?? notified
        seen = read(.seen) ?? seen
        let entries: [String: Lenient<Entry>] = read(.last) ?? [:]
        last = entries.compactMapValues(\.value)
        lastPoll = read(.lastPoll)
        schedule = read(.schedule) ?? schedule
    }
}

/// Decodes to `nil` instead of failing, so one bad element does not fail its container.
private struct Lenient<T: Decodable>: Decodable {
    let value: T?

    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

/// A missing or corrupt file gives the default state.
public func loadAppState(at url: URL) -> AppState {
    guard let data = try? Data(contentsOf: url),
          let state = try? JSONDecoder().decode(AppState.self, from: data) else { return AppState() }
    return state
}

public func saveAppState(_ s: AppState, at url: URL) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    var data = try encoder.encode(s)
    data.append(UInt8(ascii: "\n"))
    try writeAtomically(data, to: url)
}
