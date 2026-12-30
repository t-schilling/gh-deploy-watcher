import AppKit
import SwiftUI
import WatcherCore

@main
struct GhDeployWatcherApp: App {
    @State private var store = WatcherStore()

    var body: some Scene {
        MenuBarExtra {
            PanelView(store: store)
        } label: {
            MenuBarIcon(store: store)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(store: store)
                .onAppear { NSApplication.shared.activate() }
        }
    }
}

/// The logo, its face coloured by the overall state.
private struct MenuBarIcon: View {
    let store: WatcherStore
    /// In a `MenuBarExtra` label this is the menu bar's appearance, which can differ from the app's.
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let status = store.engine.menuStatus(store.config, configError: store.configError,
                                             ghProblem: store.ghProblem, error: store.globalError,
                                             offHours: store.offHours)
        Image(nsImage: logoImage(face: faceColor(status.state),
                                 outline: colorScheme == .dark ? .white : .black))
            .help(displayText(status.text))
            .accessibilityLabel(displayText(status.text))
    }
}
