import SwiftUI
import WatcherCore

/// Signing in to GitHub through gh, shown in the panel and in Settings while it is needed.
struct SignInControls: View {
    let store: WatcherStore

    var body: some View {
        switch store.signIn {
        case .starting:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Starting gh…").foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { store.cancelSignIn() }
            }
        case .waiting(let code):
            VStack(alignment: .leading, spacing: 6) {
                Text("Enter this code on GitHub (it is on your clipboard):")
                    .font(.callout)
                Text(verbatim: code)
                    .font(.title2.monospaced().weight(.semibold))
                    .textSelection(.enabled)
                HStack {
                    Button("Copy code") { store.copySignInCode() }
                    Button("Open GitHub") { store.openSignInPage() }
                    Spacer()
                    Button("Cancel") { store.cancelSignIn() }
                }
                Text("Waiting for approval…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: "Sign-in failed: \(displayText(message))")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                HStack {
                    Button("Try again") { store.startSignIn() }
                    Button("Dismiss") { store.dismissSignInError() }
                }
            }
        case .idle:
            switch store.ghStatus {
            case .notLoggedIn?:
                Button {
                    store.startSignIn()
                } label: {
                    Label("Sign in to GitHub…", systemImage: "person.crop.circle.badge.checkmark")
                }
            case .missing?:
                HStack(spacing: 4) {
                    Text("Install gh with Homebrew:")
                    Text(verbatim: "brew install gh")
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                }
                .font(.callout)
            default:
                EmptyView()
            }
        }
    }
}
