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
            Text("Settings")
                .frame(width: 320, height: 160)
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
        let state = store.engine.overall(store.config, error: store.globalError)
        Image(nsImage: logoImage(face: faceColor(state), outline: colorScheme == .dark ? .white : .black))
            .help(description(state))
            .accessibilityLabel(description(state))
    }

    private func description(_ state: OverallState) -> String {
        switch state {
        case .paused: return "Deploy watcher: polling is paused"
        case .error: return "Deploy watcher: cannot check some deploys"
        case .prdFailed: return "A PRD deploy failed"
        case .devFailed: return "A DEV deploy failed"
        case .running: return "A deploy is running"
        case .ok: return "All deploys are OK"
        }
    }
}
