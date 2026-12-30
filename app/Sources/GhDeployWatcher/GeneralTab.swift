import AppKit
import ServiceManagement
import SwiftUI
import WatcherCore

private let callsWarningThreshold = 2500

struct GeneralTab: View {
    let store: WatcherStore
    /// The draft, so the estimate shows what saving it would cost.
    let config: Config

    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?
    @State private var confirmingSignOut = false

    private var callsPerHour: Int {
        Engine.callsPerHour(visible: store.engine.visibleRefs(config).count,
                            interval: store.engine.state.interval)
    }

    var body: some View {
        Form {
            Section {
                Picker("Check every", selection: Binding(get: { store.engine.state.interval },
                                                         set: { store.setInterval($0) })) {
                    Text("1 min").tag(60)
                    Text("2 min").tag(120)
                    Text("5 min").tag(300)
                }
                Text(verbatim: "Estimated GitHub calls per hour: \(callsPerHour.formatted())")
                if callsPerHour > callsWarningThreshold {
                    Label("GitHub allows 5,000 calls per hour, shared with everything else that uses gh.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            Section {
                Toggle("Launch at login", isOn: Binding(
                    get: { loginStatus == .enabled || loginStatus == .requiresApproval },
                    set: { setLaunchAtLogin($0) }))
                LabeledContent("Status", value: loginStatusText)
                if let loginError {
                    Text(verbatim: displayText(loginError))
                        .foregroundStyle(.red)
                }
            }
            Section {
                LabeledContent("GitHub") {
                    Text(verbatim: displayText(ghText))
                        .textSelection(.enabled)
                        .multilineTextAlignment(.trailing)
                }
                if case .loggedIn(let login)? = store.ghStatus, store.signIn == .idle {
                    HStack {
                        Spacer()
                        if store.signingOut { ProgressView().controlSize(.small) }
                        Button("Switch account…") { store.startSignIn() }
                        Button("Sign out…") { confirmingSignOut = true }
                    }
                    .disabled(store.signingOut)
                    .confirmationDialog("Sign \(login) out of gh?", isPresented: $confirmingSignOut) {
                        Button("Sign out", role: .destructive) { store.signOut() }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("This also signs out gh in the terminal. Watching stops until you sign in again.")
                    }
                } else {
                    SignInControls(store: store)
                }
                if let error = store.signOutError {
                    Text(verbatim: "Sign-out failed: \(displayText(error))")
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
                LabeledContent("Config") {
                    Button("Open config file") { NSWorkspace.shared.open(store.configURL) }
                        .disabled(!FileManager.default.fileExists(atPath: store.configURL.path))
                }
            }
        }
        .formStyle(.grouped)
        .task {
            loginStatus = SMAppService.mainApp.status
            _ = await store.checkGh()
        }
        // The login item can be approved or removed in System Settings while this is open.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginStatus = SMAppService.mainApp.status
        }
    }

    private var loginStatusText: String {
        switch loginStatus {
        case .enabled: return "On"
        case .notRegistered: return "Off"
        case .requiresApproval: return "Allow it in System Settings > General > Login Items"
        case .notFound: return "Off (macOS has no record of this app yet)"
        @unknown default: return "Unknown"
        }
    }

    private var ghText: String {
        switch store.ghStatus {
        case nil: return "Checking…"
        case .loggedIn(let login)?: return "Signed in as \(login)"
        case .notLoggedIn?: return "Not signed in"
        case .missing(let message)?: return message
        case .unknown(let message)?: return "Cannot check: \(message)"
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginError = nil
        } catch {
            loginError = error.localizedDescription
        }
        loginStatus = SMAppService.mainApp.status
    }
}
