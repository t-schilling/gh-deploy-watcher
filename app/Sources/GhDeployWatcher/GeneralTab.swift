import AppKit
import ServiceManagement
import SwiftUI
import WatcherCore

private let callsWarningThreshold = 2500
/// Monday first, as `Calendar` weekdays (1 is Sunday).
private let weekdayOrder: [(day: Int, name: String)] = [
    (2, "Mon"), (3, "Tue"), (4, "Wed"), (5, "Thu"), (6, "Fri"), (7, "Sat"), (1, "Sun"),
]

struct GeneralTab: View {
    let store: WatcherStore
    /// The draft, so the estimate shows what saving it would cost.
    let config: Config

    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?
    @State private var confirmingSignOut = false

    private var callsPerHour: Int {
        Engine.callsPerHour(visible: store.engine.visibleRefs(config).count,
                            interval: store.engine.state.interval)
    }

    private var schedule: Schedule { store.engine.state.schedule }

    private var callsPerDay: Int {
        Engine.callsPerDay(visible: store.engine.visibleRefs(config).count,
                           interval: store.engine.state.interval, schedule: schedule)
    }

    @ViewBuilder private var customSchedule: some View {
        DatePicker("From", selection: timeBinding(\.start), displayedComponents: .hourAndMinute)
        DatePicker("To", selection: timeBinding(\.end), displayedComponents: .hourAndMinute)
        LabeledContent("Days") {
            HStack(spacing: 4) {
                ForEach(weekdayOrder, id: \.day) { item in
                    Toggle(item.name, isOn: dayBinding(item.day))
                        .toggleStyle(.button)
                        .controlSize(.small)
                }
            }
        }
        if schedule.weekdays.isEmpty {
            Label("No days are chosen, so the app never checks on its own.",
                  systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        } else if schedule.start == schedule.end {
            Text("Same start and end: checks all day on the chosen days.")
                .foregroundStyle(.secondary)
        } else if schedule.end < schedule.start {
            Text("Ends the next day: a window that starts on a chosen day runs past midnight.")
                .foregroundStyle(.secondary)
        }
    }

    private func scheduleBinding<T>(_ key: WritableKeyPath<Schedule, T>) -> Binding<T> {
        Binding(get: { schedule[keyPath: key] },
                set: { value in
                    var next = schedule
                    next[keyPath: key] = value
                    store.setSchedule(next)
                })
    }

    /// Minutes after midnight, shown as today's time of day.
    private func timeBinding(_ key: WritableKeyPath<Schedule, Int>) -> Binding<Date> {
        let calendar = Calendar.autoupdatingCurrent
        return Binding(get: {
            let minute = schedule[keyPath: key]
            return calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date()) ?? Date()
        }, set: { date in
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            var next = schedule
            next[keyPath: key] = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            store.setSchedule(next)
        })
    }

    private func dayBinding(_ day: Int) -> Binding<Bool> {
        Binding(get: { schedule.weekdays.contains(day) },
                set: { on in
                    var next = schedule
                    next.weekdays = on ? next.weekdays + [day] : next.weekdays.filter { $0 != day }
                    store.setSchedule(next)
                })
    }

    var body: some View {
        Form {
            Section {
                Picker("Check every", selection: Binding(get: { store.engine.state.interval },
                                                         set: { store.setInterval($0) })) {
                    Text("1 min").tag(60)
                    Text("2 min").tag(120)
                    Text("5 min").tag(300)
                }
                Picker("Check during", selection: scheduleBinding(\.mode)) {
                    Text("Always").tag(ScheduleMode.always)
                    Text("Business hours (Mon–Fri, 09:00–19:00)").tag(ScheduleMode.business)
                    Text("Custom").tag(ScheduleMode.custom)
                }
                if schedule.mode == .custom {
                    customSchedule
                }
                Text(verbatim: "Estimated GitHub calls per hour: \(callsPerHour.formatted())")
                if schedule.mode != .always {
                    Text(verbatim: "About \(callsPerDay.formatted()) a day on average")
                        .foregroundStyle(.secondary)
                }
                if callsPerHour > callsWarningThreshold {
                    Label("GitHub allows 5,000 calls per hour, shared with everything else that uses gh.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            Section {
                Toggle("Launch at login", isOn: Binding(
                    get: { loginStatus == .enabled || loginStatus == .requiresApproval },
                    set: { setLaunchAtLogin($0) }))
                LabeledContent("Status", value: loginStatusText)
                if let loginError {
                    Text(verbatim: displayText(loginError))
                        .foregroundStyle(.red)
                }
            }
            Section {
                LabeledContent("GitHub") {
                    Text(verbatim: displayText(ghText))
                        .textSelection(.enabled)
                        .multilineTextAlignment(.trailing)
                }
                if case .loggedIn(let login)? = store.ghStatus, store.signIn == .idle {
                    HStack {
                        Spacer()
                        if store.signingOut { ProgressView().controlSize(.small) }
                        Button("Switch account…") { store.startSignIn() }
                        Button("Sign out…") { confirmingSignOut = true }
                    }
                    .disabled(store.signingOut)
                    .confirmationDialog("Sign \(login) out of gh?", isPresented: $confirmingSignOut) {
                        Button("Sign out", role: .destructive) { store.signOut() }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("This also signs out gh in the terminal. Watching stops until you sign in again.")
                    }
                } else {
                    SignInControls(store: store)
                }
                if let error = store.signOutError {
                    Text(verbatim: "Sign-out failed: \(displayText(error))")
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
                LabeledContent("Config") {
                    Button("Open config file") { NSWorkspace.shared.open(store.configURL) }
                        .disabled(!FileManager.default.fileExists(atPath: store.configURL.path))
                }
            }
        }
        .formStyle(.grouped)
        .task {
            loginStatus = SMAppService.mainApp.status
            _ = await store.checkGh()
        }
        // The login item can be approved or removed in System Settings while this is open.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginStatus = SMAppService.mainApp.status
        }
    }

    private var loginStatusText: String {
        switch loginStatus {
        case .enabled: return "On"
        case .notRegistered: return "Off"
        case .requiresApproval: return "Allow it in System Settings > General > Login Items"
        case .notFound: return "Off (macOS has no record of this app yet)"
        @unknown default: return "Unknown"
        }
    }

    private var ghText: String {
        switch store.ghStatus {
        case nil: return "Checking…"
        case .loggedIn(let login)?: return "Signed in as \(login)"
        case .notLoggedIn?: return "Not signed in"
        case .missing(let message)?: return message
        case .unknown(let message)?: return "Cannot check: \(message)"
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginError = nil
        } catch {
            loginError = error.localizedDescription
        }
        loginStatus = SMAppService.mainApp.status
    }
}
