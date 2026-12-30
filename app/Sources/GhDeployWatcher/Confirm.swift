import AppKit

private let escapeKeyCode: UInt16 = 53

/// Asks before a production re-run. True only if the user chose Re-run; Cancel is the default.
@MainActor
func confirmProductionRerun(repo: String, runId: Int) -> Bool {
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = "Re-run failed jobs of run \(runId) in \(repo)? This redeploys to production."
    let cancel = alert.addButton(withTitle: "Cancel")
    // AppKit gives a button titled "Cancel" Escape instead of Return, and a button holds only one
    // key, so Return is set here and Escape is handled by the monitor below.
    cancel.keyEquivalent = "\r"
    alert.addButton(withTitle: "Re-run")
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
