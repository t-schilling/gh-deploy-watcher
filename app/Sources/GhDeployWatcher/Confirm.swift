import AppKit

private let escapeKeyCode: UInt16 = 53

/// Asks before a production re-run. True only if the user chose Re-run.
@MainActor
func confirmProductionRerun(repo: String, runId: Int, detail: String) -> Bool {
    confirm("Re-run failed jobs of run \(runId) in \(repo)? This redeploys to production.",
            detail: detail, action: "Re-run")
}

/// Asks before Settings replaces a broken config file with an empty one.
@MainActor
func confirmConfigReset() -> Bool {
    confirm("Reset config.json? Every configured repo and workflow is removed.", action: "Reset")
}

/// A warning with Cancel as the default. True only if the user chose `action`.
@MainActor
private func confirm(_ message: String, detail: String = "", action: String) -> Bool {
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = message
    alert.informativeText = detail
    let cancel = alert.addButton(withTitle: "Cancel")
    // AppKit gives a button titled "Cancel" Escape instead of Return, and a button holds only one
    // key, so Return is set here and Escape is handled by the monitor below.
    cancel.keyEquivalent = "\r"
    alert.addButton(withTitle: action)
    // The app has no Dock icon, so the alert would otherwise open behind other windows.
    NSApplication.shared.activate(ignoringOtherApps: true)
    let escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
        guard event.keyCode == escapeKeyCode, event.window === alert.window else { return event }
        cancel.performClick(nil)
        return nil
    }
    defer { escape.map(NSEvent.removeMonitor) }
    return alert.runModal() == .alertSecondButtonReturn
}
