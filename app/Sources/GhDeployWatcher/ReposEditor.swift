import SwiftUI
import WatcherCore

/// The Repos tab: edits the draft, and writes it only on Save.
struct ReposEditor: View {
    let store: WatcherStore
    @Binding var draft: ConfigDraft
    @State private var saveError: String?
    @State private var addingRepo = false

    var body: some View {
        Group {
            if let message = store.configError {
                broken(message)
            } else {
                editor
            }
        }
        .padding(12)
    }

    private func broken(_ message: String) -> some View {
        VStack(spacing: 12) {
            errorText("config.json: \(message)")
            Text("Fix the file by hand, or reset it to start over.")
                .foregroundStyle(.secondary)
            if let saveError { errorText(saveError) }
            Button("Reset config…", action: reset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            if draft.config.repos.isEmpty {
                Text("No repos configured")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                list
            }
            if let saveError { errorText(saveError) }
            footer
        }
        .sheet(isPresented: $addingRepo) {
            AddRepoSheet(store: store, config: draft.config) { repo, workflows in
                draft.config.add(workflows, to: repo)
            }
        }
    }

    private var list: some View {
        List {
            ForEach(Array(draft.config.repos.enumerated()), id: \.offset) { index, repo in
                Section {
                    ForEach(repo.workflows, id: \.file) { workflow in
                        row(repo: repo.repo, workflow: workflow)
                    }
                } header: {
                    HStack {
                        Text(verbatim: repo.repo)
                        Spacer()
                        Button("Remove repo") { draft.config.repos.remove(at: index) }
                            .controlSize(.small)
                    }
                }
            }
        }
    }

    private func row(repo: String, workflow: Workflow) -> some View {
        // By repo and file rather than by position, which goes stale when a row is removed.
        let binding = Binding(get: { draft.config.workflow(workflow.file, in: repo) ?? workflow },
                              set: { draft.config.setWorkflow($0, in: repo) })
        return HStack {
            Text(verbatim: displayText(workflow.file))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(displayText(workflow.file))
            TextField("Label", text: binding.label)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(width: 180)
            EnvPicker(env: binding.env)
            Button { draft.config.removeWorkflow(workflow.file, from: repo) } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .help("Remove workflow")
            .accessibilityLabel("Remove workflow")
        }
    }

    private var footer: some View {
        HStack {
            Button { addingRepo = true } label: { Label("Add repo…", systemImage: "plus") }
            Spacer()
            Button("Cancel", action: discard)
                .disabled(!draft.isModified)
            Button("Save", action: save)
                .keyboardShortcut("s")
                .disabled(!draft.isModified)
        }
    }

    private func errorText(_ message: String) -> some View {
        Text(verbatim: displayText(message))
            .foregroundStyle(.red)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func discard() {
        saveError = nil
        store.reloadConfig()
        draft = ConfigDraft(store.config)
    }

    private func save() {
        store.reloadConfig()
        if store.configError == nil && store.config != draft.base {
            saveError = "config.json changed on disk since you started editing. Press Cancel to load it."
            return
        }
        do {
            try store.save(draft.config.cleaningLabels())
            saveError = nil
            draft = ConfigDraft(store.config)
        } catch {
            saveError = (error as? ConfigError)?.message ?? error.localizedDescription
        }
    }

    private func reset() {
        guard confirmConfigReset() else { return }
        do {
            try store.save(Config(), force: true)
            saveError = nil
            draft = ConfigDraft(store.config)
        } catch {
            saveError = (error as? ConfigError)?.message ?? error.localizedDescription
        }
    }
}

struct EnvPicker: View {
    @Binding var env: Env

    var body: some View {
        Picker("Environment", selection: $env) {
            Text("PRD").tag(Env.prd)
            Text("DEV").tag(Env.dev)
        }
        .labelsHidden()
        .fixedSize()
    }
}
