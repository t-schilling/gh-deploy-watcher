import SwiftUI
import WatcherCore

/// One repo: a header that collapses it, and the workflows the filter shows.
struct RepoSection: View {
    let store: WatcherStore
    let repo: RepoConfig

    private var collapsed: Bool { store.engine.state.collapsed.contains(repo.repo) }

    private var visible: [WorkflowRef] {
        repo.workflows
            .filter { envVisible($0.env, store.engine.state.filter) }
            .map { WorkflowRef(repo: repo.repo, file: $0.file, env: $0.env, label: $0.label) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { store.toggle(repo.repo) } label: {
                header
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(repo.repo)

            if !collapsed {
                ForEach(visible, id: \.key) { ref in
                    WorkflowRow(store: store, ref: ref)
                        .padding(.leading, 16)
                }
            }
        }
    }

    @ViewBuilder private var header: some View {
        if collapsed {
            let summary = Text(verbatim: store.engine.summary(repo: repo))
                .foregroundStyle(.secondary)
            // A long summary goes on its own line rather than squeezing the repo name away.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    title.fixedSize()
                    Spacer(minLength: 0)
                    summary.fixedSize()
                }
                VStack(alignment: .leading, spacing: 2) {
                    title
                    summary.padding(.leading, 16)
                }
            }
        } else {
            title
        }
    }

    private var title: some View {
        HStack(spacing: 6) {
            Text(verbatim: collapsed ? "▸" : "▾")
                .frame(width: 10)
            Text(verbatim: repo.repo)
                .fontWeight(.semibold)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}
