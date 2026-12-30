import AppKit
import SwiftUI

@main
struct GhDeployWatcherApp: App {
    @State private var store = WatcherStore()

    var body: some Scene {
        MenuBarExtra {
            VStack(spacing: 8) {
                Text("GH Deploy Watcher")
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }
            .padding()
        } label: {
            Image(systemName: "magnifyingglass")
        }
        .menuBarExtraStyle(.window)
    }
}
