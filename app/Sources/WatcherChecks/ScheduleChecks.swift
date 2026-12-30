import Foundation
import WatcherCore

private let mon = 2, tue = 3, wed = 4, thu = 5, fri = 6, sat = 7, sun = 1

private func calendar(_ zone: String = "America/Santiago") -> Calendar {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: zone)!
    return cal
}

/// 2026-12-28 is a Monday.
private func at(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 12, year: Int = 2026,
                cal: Calendar = calendar()) -> Date {
    cal.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

private func custom(_ start: Int, _ end: Int, _ days: [Int]) -> Schedule {
    Schedule(mode: .custom, start: start, end: end, weekdays: days)
}

private let business = Schedule(mode: .business)

let scheduleSuites: [(String, () -> Void)] = [
    ("scheduleDefaultsToAlways", {
        let s = Schedule()
        checkEqual(s.mode, .always)
        checkEqual(s.start, 9 * 60)
        checkEqual(s.end, 19 * 60)
        checkEqual(s.weekdays, [mon, tue, wed, thu, fri])
        check(s.isActive(at: at(26, 3), calendar: calendar()), "always is active on a Saturday night")
        checkEqual(s.nextStart(after: at(26, 3), calendar: calendar()), nil)
        checkEqual(AppState().schedule, s)
    }),
    ("scheduleBusinessHours", {
        let cal = calendar()
        // Monday 28th.
        check(!business.isActive(at: at(28, 8, 59), calendar: cal), "08:59 is before")
        check(business.isActive(at: at(28, 9), calendar: cal), "09:00 is inside")
        check(business.isActive(at: at(28, 18, 59), calendar: cal), "18:59 is inside")
        check(!business.isActive(at: at(28, 19), calendar: cal), "19:00 is after")
        check(business.isActive(at: at(1, 12, month: 1, year: 2027), calendar: cal), "Friday noon")
        check(!business.isActive(at: at(26, 12), calendar: cal), "Saturday noon")
        check(!business.isActive(at: at(27, 12), calendar: cal), "Sunday noon")
    }),
    ("scheduleBusinessIgnoresCustomFields", {
        let s = Schedule(mode: .business, start: 0, end: 60, weekdays: [sat])
        check(s.isActive(at: at(28, 10), calendar: calendar()), "business is always Mon–Fri 09–19")
        check(!s.isActive(at: at(26, 0, 30), calendar: calendar()), "custom fields are unused")
    }),
    ("scheduleNextStart", {
        let cal = calendar()
        checkEqual(business.nextStart(after: at(28, 8), calendar: cal), at(28, 9))
        checkEqual(business.nextStart(after: at(29, 20), calendar: cal), at(30, 9))
        // Friday evening to Monday morning.
        checkEqual(business.nextStart(after: at(1, 19, month: 1, year: 2027), calendar: cal),
                   at(4, 9, month: 1, year: 2027))
        checkEqual(business.nextStart(after: at(26, 12), calendar: cal), at(28, 9))
        // Strictly after: at 09:00 itself the next start is the following day's.
        checkEqual(business.nextStart(after: at(28, 9), calendar: cal), at(29, 9))
    }),
    ("scheduleCrossesMidnight", {
        let cal = calendar()
        // Friday 22:00 to Saturday 02:00 only; Friday is 1 January 2027.
        let s = custom(22 * 60, 2 * 60, [fri])
        check(s.isActive(at: at(1, 23, month: 1, year: 2027), calendar: cal), "Friday 23:00")
        check(s.isActive(at: at(2, 1, 59, month: 1, year: 2027), calendar: cal), "Saturday 01:59")
        check(!s.isActive(at: at(2, 2, month: 1, year: 2027), calendar: cal), "Saturday 02:00")
        check(!s.isActive(at: at(2, 23, month: 1, year: 2027), calendar: cal), "Saturday 23:00")
        check(!s.isActive(at: at(1, 1, month: 1, year: 2027), calendar: cal), "Friday 01:00 is Thursday's")
        checkEqual(s.nextStart(after: at(2, 3, month: 1, year: 2027), calendar: cal),
                   at(8, 22, month: 1, year: 2027))
    }),
    ("scheduleSameStartAndEndIsAllDay", {
        let cal = calendar()
        let s = custom(9 * 60, 9 * 60, [mon])
        check(s.isActive(at: at(28, 10), calendar: cal), "Monday 10:00")
        check(s.isActive(at: at(29, 8, 59), calendar: cal), "Tuesday 08:59")
        check(!s.isActive(at: at(29, 9), calendar: cal), "Tuesday 09:00")
        check(!s.isActive(at: at(28, 8, 59), calendar: cal), "Monday 08:59")
    }),
    ("scheduleNoDaysNeverActive", {
        let s = custom(9 * 60, 19 * 60, [])
        check(!s.isActive(at: at(28, 10), calendar: calendar()), "no day chosen")
        checkEqual(s.nextStart(after: at(28, 10), calendar: calendar()), nil)
    }),
    ("scheduleDaylightSaving", {
        // New York springs forward on 8 March 2026 at 02:00, so 02:30 does not exist that day.
        let cal = calendar("America/New_York")
        let s = custom(2 * 60 + 30, 4 * 60, [sun])
        let saturday = at(7, 12, month: 3, cal: cal)
        guard let next = s.nextStart(after: saturday, calendar: cal) else {
            return check(false, "no next start")
        }
        check(next > saturday, "next start is later")
        check(cal.isDate(next, inSameDayAs: at(8, 12, month: 3, cal: cal)), "same Sunday")
        check(s.isActive(at: next, calendar: cal), "active at its own start")
        check(s.isActive(at: at(8, 3, 45, month: 3, cal: cal), calendar: cal), "03:45 is inside")
        check(!s.isActive(at: at(8, 4, month: 3, cal: cal), calendar: cal), "04:00 is after")
    }),
    ("scheduleNormalizes", {
        let s = Schedule(mode: .custom, start: -5, end: 5000, weekdays: [0, 9, fri, mon, mon])
        checkEqual(s.start, 0)
        checkEqual(s.end, 1439)
        checkEqual(s.weekdays, [mon, fri])
    }),
    ("scheduleDecodesLeniently", {
        func decode(_ text: String) -> Schedule? {
            try? JSONDecoder().decode(Schedule.self, from: Data(text.utf8))
        }
        checkEqual(decode("{}"), Schedule())
        checkEqual(decode(#"{"mode":"night","start":"x","end":600,"weekdays":[7,1,99]}"#),
                   Schedule(mode: .always, start: 540, end: 600, weekdays: [sun, sat]))
        checkEqual(decode(#"{"mode":"custom","start":60,"end":120,"weekdays":[3]}"#),
                   custom(60, 120, [tue]))
    }),
    ("scheduleInAppState", {
        withTempDir { dir in
            let path = dir.appendingPathComponent("app-state.json")
            var state = AppState()
            state.schedule = custom(8 * 60, 18 * 60, [mon, wed])
            try saveAppState(state, at: path)
            checkEqual(loadAppState(at: path), state)
            try Data(#"{"polling":true,"schedule":"bad"}"#.utf8).write(to: path)
            let loaded = loadAppState(at: path)
            checkEqual(loaded.polling, true)
            checkEqual(loaded.schedule, Schedule())
        }
    }),
    ("scheduleResumeText", {
        let cal = calendar()
        let fmt = { (next: Date, now: Date) in resumeText(next, now: now, calendar: cal) }
        checkEqual(fmt(at(28, 9), at(28, 7)), "Resumes at 09:00")
        checkEqual(fmt(at(29, 9), at(28, 20)), "Resumes tomorrow at 09:00")
        checkEqual(fmt(at(4, 9, month: 1, year: 2027), at(1, 19, month: 1, year: 2027)),
                   "Resumes Monday at 09:00")
    }),
    ("scheduleActiveHoursPerWeek", {
        checkEqual(Schedule().activeSecondsPerWeek, 7 * 86_400)
        checkEqual(business.activeSecondsPerWeek, 5 * 10 * 3600)
        checkEqual(custom(22 * 60, 2 * 60, [fri]).activeSecondsPerWeek, 4 * 3600)
        checkEqual(custom(9 * 60, 9 * 60, [mon]).activeSecondsPerWeek, 86_400)
        checkEqual(custom(9 * 60, 19 * 60, []).activeSecondsPerWeek, 0)
        // 4 workflows every minute, 50 h a week: 12,000 calls a week, about 1,714 a day.
        checkEqual(Engine.callsPerDay(visible: 4, interval: 60, schedule: business), 1714)
        checkEqual(Engine.callsPerDay(visible: 4, interval: 60, schedule: Schedule()), 5760)
    }),
    ("scheduleOffHoursMenuStatus", {
        let cfg = Config(repos: [RepoConfig(repo: "acme/api",
                                            workflows: [Workflow(file: "d.yml", env: .prd, label: "PRD")])])
        let engine = Engine(state: AppState(polling: true))
        let off = engine.menuStatus(cfg, configError: nil, ghProblem: nil, error: nil, offHours: true)
        checkEqual(off, MenuStatus(state: .paused, text: "Deploy watcher: outside active hours"))
        checkEqual(engine.menuStatus(cfg, configError: nil, ghProblem: nil, error: nil, offHours: false).state, .ok)
        // A broken gh still shows, and a stopped watcher is plain paused.
        checkEqual(engine.menuStatus(cfg, configError: nil, ghProblem: "gh missing", error: nil,
                                     offHours: true).state, .error)
        let stopped = Engine(state: AppState(polling: false))
        checkEqual(stopped.menuStatus(cfg, configError: nil, ghProblem: nil, error: nil, offHours: true).text,
                   "Deploy watcher: polling is paused")
    }),
]
