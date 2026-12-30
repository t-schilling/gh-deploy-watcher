import SwiftUI
import WatcherCore

/// An edited copy of the config, and the config it was copied from.
struct ConfigDraft: Equatable {
    var base: Config
    var config: Config

    init(_ config: Config) {
        base = config
        self.config = config
    }

    var isModified: Bool { config != base }
}

struct SettingsView: View {
    let store: WatcherStore
    /// Held here so it survives a change of tab, and so General can count the draft's workflows.
    @State private var draft: ConfigDraft

    init(store: WatcherStore) {
        self.store = store
        _draft = State(initialValue: ConfigDraft(store.config))
    }

    var body: some View {
        TabView {
            ReposEditor(store: store, draft: $draft)
                .tabItem { Label("Repos", systemImage: "folder") }
            GeneralTab(store: store, config: draft.config)
                .tabItem { Label("General", systemImage: "gearshape") }
        }
        .frame(width: 560, height: 460)
        .onAppear {
            store.reloadConfig()
            follow(store.config)
        }
        .onChange(of: store.config) { _, config in follow(config) }
    }

    /// An untouched draft follows the file; one with edits is kept, and Save refuses it.
    private func follow(_ config: Config) {
        if !draft.isModified { draft = ConfigDraft(config) }
    }
}
