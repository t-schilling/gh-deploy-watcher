import AppKit
import SwiftUI
import WatcherCore

private let panelWidth: CGFloat = 400
private let maxListHeight: CGFloat = 520

struct PanelView: View {
    let store: WatcherStore
    @State private var listHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            errorLines
            if store.engine.state.polling && store.offHours {
                OffHoursLine(store: store)
            }
            SignInControls(store: store)
            Divider()
            if store.config.repos.isEmpty {
                emptyState
            } else {
                repoList
            }
            Divider()
            footer
        }
        .padding(12)
        .frame(width: panelWidth)
        .onAppear {
            store.reloadConfig()
            store.recheckGh()
        }
    }

    private var header: some View {
        HStack {
            Picker("View", selection: Binding(get: { store.engine.state.filter },
                                              set: { store.setFilter($0) })) {
                Text("Both").tag(Filter.both)
                Text("PRD").tag(Filter.prd)
                Text("DEV").tag(Filter.dev)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Spacer()
            Button { store.pollNow() } label: {
                Label("Poll now", systemImage: "arrow.clockwise")
            }
            .disabled(store.isPolling)
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(lastPollText(store.engine.state.lastPoll, now: Date()))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .help("Last poll")
        }
    }

    @ViewBuilder private var errorLines: some View {
        // An unusable gh also fails every pass, so one line is enough.
        if let message = store.ghProblem ?? store.globalError {
            ErrorLine(text: message)
        }
        if let message = store.configError {
            ErrorLine(text: "config.json: \(message)")
        }
    }

    private var repoList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                // By position and name: a repo may be listed twice.
                ForEach(listed(store.config.repos)) { item in
                    RepoSection(store: store, repo: item.repo)
                }
            }
            .background(GeometryReader { proxy in
                Color.clear.preference(key: ListHeight.self, value: proxy.size.height)
            })
        }
        // A scroll view has no height of its own, so the panel would collapse it.
        .frame(height: min(listHeight, maxListHeight))
        .onPreferenceChange(ListHeight.self) { listHeight = $0 }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Text("No repos configured")
                .foregroundStyle(.secondary)
            SettingsButton(title: "Open Settings…")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    private var footer: some View {
        HStack {
            if store.engine.state.polling {
                Button { store.stop() } label: { Label("Stop polling", systemImage: "pause.fill") }
            } else {
                Button { store.start() } label: { Label("Start polling", systemImage: "play.fill") }
            }
            Spacer()
            SettingsButton(title: "Settings…")
            Button("Quit") { NSApplication.shared.terminate(nil) }
        }
    }
}

/// Opens the Settings window in front of other apps; without a Dock icon it would open behind them.
private struct SettingsButton: View {
    let title: String

    var body: some View {
        SettingsLink {
            Label(title, systemImage: "gearshape")
        }
        .simultaneousGesture(TapGesture().onEnded { NSApplication.shared.activate() })
    }
}

/// Says that the app is not polling on its own, and until when.
private struct OffHoursLine: View {
    let store: WatcherStore

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            Label {
                Text(verbatim: "Outside active hours. " + resume(now: context.date))
            } icon: {
                Image(systemName: "moon.zzz.fill")
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
        }
    }

    private func resume(now: Date) -> String {
        guard let next = store.nextActiveStart else { return "No days are chosen in Settings." }
        return resumeText(next, now: now, calendar: .autoupdatingCurrent) + "."
    }
}

private struct ErrorLine: View {
    let text: String

    var body: some View {
        Label {
            Text(verbatim: displayText(text))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
        .font(.callout)
    }
}

private struct ListedRepo: Identifiable {
    let id: String
    let repo: RepoConfig
}

private func listed(_ repos: [RepoConfig]) -> [ListedRepo] {
    repos.enumerated().map { ListedRepo(id: "\($0.offset):\($0.element.repo)", repo: $0.element) }
}

private struct ListHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Error text made safe to show: one line per space, without control or bidi characters.
func displayText(_ text: String) -> String {
    clean(text.components(separatedBy: .newlines).joined(separator: " "))
}

/// Seconds, minutes, hours or days since the last poll, rounded down.
private func lastPollText(_ lastPoll: Double?, now: Date) -> String {
    guard let lastPoll else { return "never" }
    let elapsed = now.timeIntervalSince1970 - lastPoll
    guard elapsed.isFinite else { return "never" }
    let secs = Int(min(max(0, elapsed), 1e12))
    if secs < 60 { return "\(secs)s ago" }
    if secs < 3600 { return "\(secs / 60)m ago" }
    if secs < 86400 { return "\(secs / 3600)h ago" }
    return "\(secs / 86400)d ago"
}
