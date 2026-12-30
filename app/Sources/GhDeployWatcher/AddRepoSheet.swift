import SwiftUI
import WatcherCore

/// A workflow the sheet offers, with what will be saved if it is checked.
private struct Candidate: Identifiable {
    let name: String
    let state: String
    var workflow: Workflow
    var selected: Bool

    var id: String { workflow.file }
}

private enum Loading<Value> {
    case busy
    case done(Value)
    case failed(String)
}

/// Picks a repo, then which of its workflows to add to the draft.
struct AddRepoSheet: View {
    let store: WatcherStore
    let config: Config
    let add: (String, [Workflow]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var repos: Loading<[String]> = .busy
    @State private var query = ""
    @State private var repo: String?
    @State private var candidates: Loading<[Candidate]> = .busy
    /// Bumped by Retry to run the load again.
    @State private var attempt = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let repo {
                workflowStep(repo)
            } else {
                repoStep
            }
        }
        .padding(16)
        .frame(width: 520, height: 420)
    }

    @ViewBuilder private var repoStep: some View {
        Text("Add repo").font(.headline)
        TextField("Search repos", text: $query)
            .textFieldStyle(.roundedBorder)
        content(repos, progress: "Loading repositories…") { all in
            let shown = query.isEmpty ? all : all.filter { $0.localizedCaseInsensitiveContains(query) }
            List(shown, id: \.self) { name in
                Button { choose(name) } label: {
                    Text(verbatim: name)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .overlay {
                if shown.isEmpty {
                    Text(all.isEmpty ? "No repos found" : "No repos match your search")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .task(id: attempt) { await loadRepos() }
        HStack {
            Spacer()
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
    }

    @ViewBuilder private func workflowStep(_ repo: String) -> some View {
        Text(verbatim: repo).font(.headline)
        content(candidates) { list in
            if list.isEmpty {
                Text("No workflows left to add in this repo")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(list) { candidate in row(candidate) }
            }
        }
        .task(id: attempt) { await loadWorkflows(repo) }
        HStack {
            Button("Back") { self.repo = nil }
            Spacer()
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Add") {
                add(repo, chosen)
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
            .disabled(chosen.isEmpty)
        }
    }

    private func row(_ candidate: Candidate) -> some View {
        let binding = Binding(
            get: { list.first { $0.id == candidate.id } ?? candidate },
            set: { new in candidates = .done(list.map { $0.id == new.id ? new : $0 }) })
        return HStack {
            Toggle(isOn: binding.selected) {
                VStack(alignment: .leading) {
                    Text(verbatim: candidate.name)
                        .lineLimit(1)
                    Text(verbatim: candidate.state == "active"
                        ? candidate.workflow.file : "\(candidate.workflow.file) · \(candidate.state)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            TextField("Label", text: binding.workflow.label)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(width: 160)
                .disabled(!binding.wrappedValue.selected)
            EnvPicker(env: binding.workflow.env)
                .disabled(!binding.wrappedValue.selected)
        }
    }

    private var list: [Candidate] {
        if case .done(let list) = candidates { return list }
        return []
    }

    private var chosen: [Workflow] {
        list.filter(\.selected).map(\.workflow)
    }

    private func choose(_ name: String) {
        candidates = .busy
        repo = name
    }

    @ViewBuilder private func content<Value, Content: View>(
        _ loading: Loading<Value>, progress: String? = nil, @ViewBuilder done: (Value) -> Content
    ) -> some View {
        switch loading {
        case .busy:
            Group {
                if let progress {
                    ProgressView(progress)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            VStack(spacing: 8) {
                Text(verbatim: displayText(message))
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                Button("Retry") { attempt += 1 }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .done(let value):
            done(value)
        }
    }

    private func loadRepos() async {
        // Coming back from the workflow step keeps the list already loaded.
        if case .done = repos { return }
        repos = .busy
        do {
            repos = .done(try await store.fetchRepos().filter(validRepoName))
        } catch {
            repos = .failed(message(error))
        }
    }

    private func loadWorkflows(_ repo: String) async {
        candidates = .busy
        do {
            let all = try await store.fetchWorkflows(of: repo)
            // Back or another repo may have been chosen meanwhile.
            guard !Task.isCancelled else { return }
            let preselected = Set(preselect(all).map(\.path))
            candidates = .done(offerableWorkflows(all, repo: repo, config: config).map { info in
                let (env, label) = suggestForSettings(info)
                return Candidate(name: clean(info.name), state: clean(info.state),
                                 workflow: Workflow(file: info.file, env: env, label: label),
                                 selected: preselected.contains(info.path))
            })
        } catch {
            guard !Task.isCancelled else { return }
            candidates = .failed(message(error))
        }
    }

    private func message(_ error: Error) -> String {
        guard let failure = error as? GhError else { return error.localizedDescription }
        switch failure.kind {
        case .auth: return "Not signed in to GitHub: sign in under General"
        default: return failure.message.isEmpty ? failure.kind.rawValue : failure.message
        }
    }
}
