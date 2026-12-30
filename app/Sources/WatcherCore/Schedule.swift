import Foundation

private let minutesPerDay = 24 * 60
/// `Calendar` weekdays: 1 is Sunday, 7 is Saturday.
private let validWeekdays = 1...7
private let businessStart = 9 * 60
private let businessEnd = 19 * 60
private let businessDays = [2, 3, 4, 5, 6]

public enum ScheduleMode: String, Codable, CaseIterable, Sendable {
    /// Around the clock.
    case always
    /// Monday to Friday, 09:00 to 19:00.
    case business
    /// `start`, `end` and `weekdays`.
    case custom
}

/// When the app polls on its own. A window opens on each chosen weekday at `start` and closes at
/// `end`, on the next day when `end` is not after `start` (equal means a whole day). Times are
/// minutes after midnight, local time.
///
/// `start`, `end` and `weekdays` are kept in every mode, so Custom starts from what was last chosen
/// (at first, business hours), but only `custom` uses them.
public struct Schedule: Codable, Equatable, Sendable {
    public var mode: ScheduleMode
    public var start: Int {
        didSet { start = clampMinute(start) }
    }
    public var end: Int {
        didSet { end = clampMinute(end) }
    }
    /// Sorted, without repeats.
    public var weekdays: [Int] {
        didSet { weekdays = cleanWeekdays(weekdays) }
    }

    /// The defaults are business hours, so Custom starts from them.
    public init(mode: ScheduleMode = .always, start: Int = 9 * 60, end: Int = 19 * 60,
                weekdays: [Int] = [2, 3, 4, 5, 6]) {
        self.mode = mode
        self.start = clampMinute(start)
        self.end = clampMinute(end)
        self.weekdays = cleanWeekdays(weekdays)
    }

    /// A missing or bad field keeps its default.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys) -> T? {
            try? c.decode(T.self, forKey: key)
        }
        let defaults = Schedule()
        self.init(mode: read(.mode) ?? defaults.mode, start: read(.start) ?? defaults.start,
                  end: read(.end) ?? defaults.end, weekdays: read(.weekdays) ?? defaults.weekdays)
    }

    /// The window the mode uses; `nil` for `always`.
    private var window: (start: Int, end: Int, weekdays: [Int])? {
        switch mode {
        case .always: return nil
        case .business: return (businessStart, businessEnd, businessDays)
        case .custom: return (start, end, weekdays)
        }
    }

    public func isActive(at date: Date, calendar: Calendar = .current) -> Bool {
        guard let window else { return true }
        let today = calendar.startOfDay(for: date)
        // A window that crosses midnight began the day before.
        for offset in [0, -1] {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  window.weekdays.contains(calendar.component(.weekday, from: day)),
                  let (opens, closes) = bounds(of: day, window, calendar) else { continue }
            if opens <= date && date < closes { return true }
        }
        return false
    }

    /// The first window start strictly after `date`; `nil` for `always` or when no day is chosen.
    public func nextStart(after date: Date, calendar: Calendar = .current) -> Date? {
        guard let window, !window.weekdays.isEmpty else { return nil }
        let today = calendar.startOfDay(for: date)
        for offset in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  window.weekdays.contains(calendar.component(.weekday, from: day)),
                  let (opens, _) = bounds(of: day, window, calendar),
                  opens > date else { continue }
            return opens
        }
        return nil
    }

    /// How long the schedule is open in a week, in wall-clock time.
    public var activeSecondsPerWeek: Int {
        guard let window else { return 7 * 86_400 }
        var length = (window.end - window.start + minutesPerDay) % minutesPerDay
        if length == 0 { length = minutesPerDay }
        return window.weekdays.count * length * 60
    }
}

/// When the window of `day` (a start of day) opens and closes. In a daylight-saving gap the time
/// moves to the next one that exists.
private func bounds(of day: Date, _ window: (start: Int, end: Int, weekdays: [Int]),
                    _ calendar: Calendar) -> (Date, Date)? {
    let endDay = window.end > window.start ? day : calendar.date(byAdding: .day, value: 1, to: day)
    guard let endDay,
          let opens = time(window.start, on: day, calendar),
          let closes = time(window.end, on: endDay, calendar) else { return nil }
    return (opens, closes)
}

private func time(_ minute: Int, on day: Date, _ calendar: Calendar) -> Date? {
    calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day,
                  matchingPolicy: .nextTime)
}

private func clampMinute(_ m: Int) -> Int {
    min(max(0, m), minutesPerDay - 1)
}

private func cleanWeekdays(_ days: [Int]) -> [Int] {
    Array(Set(days.filter(validWeekdays.contains))).sorted()
}

/// "Resumes at 09:00", "Resumes tomorrow at 09:00" or "Resumes Monday at 09:00".
public func resumeText(_ next: Date, now: Date, calendar: Calendar = .current) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = calendar
    formatter.timeZone = calendar.timeZone
    formatter.dateFormat = "HH:mm"
    let clock = formatter.string(from: next)
    if calendar.isDate(next, inSameDayAs: now) { return "Resumes at \(clock)" }
    if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
       calendar.isDate(next, inSameDayAs: tomorrow) {
        return "Resumes tomorrow at \(clock)"
    }
    formatter.dateFormat = "EEEE"
    return "Resumes \(formatter.string(from: next)) at \(clock)"
}
