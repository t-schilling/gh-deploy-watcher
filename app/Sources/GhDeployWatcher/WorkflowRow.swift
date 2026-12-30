import SwiftUI
import WatcherCore

/// Status dot, label, status word, age and ref of one workflow; clicking opens the run.
struct WorkflowRow: View {
    let store: WatcherStore
    let ref: WorkflowRef

    private var entry: Entry? { store.engine.state.last[ref.key] }

    private var run: Run? {
        if case .run(let run)? = entry { return run }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Button {
                    if let run { store.open(run) }
                } label: {
                    summary.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(run.map(\.title) ?? "")

                if let run, classify(run) == .failed {
                    Button("Re-run") { store.rerun(ref, run) }
                        .controlSize(.small)
                        .disabled(store.isPolling)
                }
            }
            if case .error(let message)? = entry {
                Text(verbatim: displayText(message))
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(3)
                    .padding(.leading, 16)
                    .help(displayText(message))
            }
        }
        .frame(minHeight: 20)
    }

    private var summary: some View {
        HStack(spacing: 8) {
            dot.frame(width: 8)
            Text(verbatim: ref.label)
                .lineLimit(1)
                .frame(width: 80, alignment: .leading)
            Text(statusWord)
                .lineLimit(1)
                .frame(width: run == nil ? nil : 64, alignment: .leading)
            if let run {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(ageText(run.createdAt, now: Date()))
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .foregroundStyle(.secondary)
                .frame(width: 36, alignment: .trailing)
                Text(verbatim: runRef(run.title))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var dot: some View {
        if case .error? = entry {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 9))
                .foregroundStyle(.orange)
        } else {
            Circle()
                .fill(Color(nsColor: classColor(classify(run))))
                .frame(width: 8, height: 8)
        }
    }

    private var statusWord: String {
        if case .error? = entry { return "error" }
        switch classify(run) {
        case .none: return "no runs yet"
        case .success: return "ok"
        case let other: return other.rawValue
        }
    }
}
