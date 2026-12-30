import AppKit

/// Asks before a production re-run. True only if the user chose Re-run; Cancel is the default.
@MainActor
func confirmProductionRerun(repo: String, runId: Int) -> Bool {
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = "Re-run failed jobs of run \(runId) in \(repo)? This redeploys to production."
    alert.addButton(withTitle: "Cancel")
    alert.addButton(withTitle: "Re-run")
    // The app has no Dock icon, so the alert would otherwise open behind other windows.
    NSApplication.shared.activate(ignoringOtherApps: true)
    return alert.runModal() == .alertSecondButtonReturn
}
