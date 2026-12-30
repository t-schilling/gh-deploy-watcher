import Foundation
import WatcherCore

func deviceCodeIsParsed() {
    let printed = "\n! First copy your one-time code: 0697-2BE7\nOpen this URL to continue in your web browser: https://github.com/login/device\n"
    checkEqual(parseDeviceCode(printed), "0697-2BE7")
    checkEqual(parseDeviceCode("! First copy your one-time code: 06"), nil)
    checkEqual(parseDeviceCode(""), nil)
    checkEqual(parseDeviceCode("one-time code: abcd-efgh"), nil)
}

func signInLeavesGitProtocolAlone() {
    check(!signInArgs.contains("--git-protocol") && !signInArgs.contains("-p"),
          "gh would rewrite the user's git protocol")
    check(signInArgs.contains("--web"), "the browser flow needs --web")
    checkEqual(signOutArgs(user: "octo"), ["auth", "logout", "--hostname", "github.com", "--user", "octo"])
}

/// What the callbacks saw, shared with the background queue they run on.
private final class Seen: @unchecked Sendable {
    let lock = NSLock()
    var text = ""
    var end: LongRunEnd?
    var handle: LongRun?
}

/// Starts the fake gh and waits for it to end; returns the output seen and how it ended.
private func startAndWait(_ dir: URL, timeout: TimeInterval = 10,
                          cancelWhen: (@Sendable (String) -> Bool)? = nil) throws -> (String, LongRunEnd?) {
    let done = DispatchSemaphore(value: 0)
    let seen = Seen()
    let handle = try ghRunner(dir).start(signInArgs, timeout: timeout, onOutput: { text in
        let run: LongRun? = seen.lock.withLock {
            seen.text = text
            return seen.handle
        }
        if cancelWhen?(text) == true { run?.cancel() }
    }, completion: { result in
        seen.lock.withLock { seen.end = result }
        done.signal()
    })
    let early: String = seen.lock.withLock {
        seen.handle = handle
        return seen.text
    }
    // The code may have arrived before the handle was stored.
    if cancelWhen?(early) == true { handle.cancel() }
    if done.wait(timeout: .now() + 20) == .timedOut { check(false, "the run never ended") }
    return seen.lock.withLock { (seen.text, seen.end) }
}

func signInSucceeds() {
    withFakeGh(#"""
    [ "$*" = "auth login --web --hostname github.com" ] || { echo "bad args: $*" >&2; exit 2; }
    echo "! First copy your one-time code: AB12-CD34" >&2
    /bin/sleep 1
    echo "✓ Logged in" >&2
    """#) { dir in
        let (seen, end) = try startAndWait(dir)
        checkEqual(end, .success)
        checkEqual(parseDeviceCode(seen), "AB12-CD34")
    }
}

func signInFailureCarriesMessage() {
    withFakeGh(#"""
    echo "! First copy your one-time code: AB12-CD34" >&2
    echo "error: the device code expired" >&2
    exit 1
    """#) { dir in
        let (_, end) = try startAndWait(dir)
        guard case .failure(let error)? = end else { return check(false, "expected failure, got \(String(describing: end))") }
        check(error.message.contains("device code expired"), "message: \(error.message)")
    }
}

func signInCanBeCancelled() {
    withFakeGh(#"""
    echo "! First copy your one-time code: AB12-CD34" >&2
    exec /bin/sleep 30
    """#) { dir in
        let started = Date()
        let (_, end) = try startAndWait(dir, cancelWhen: { parseDeviceCode($0) != nil })
        checkEqual(end, .cancelled)
        check(Date().timeIntervalSince(started) < 10, "cancel did not stop gh")
    }
}

func signInTimesOut() {
    withFakeGh("exec /bin/sleep 30") { dir in
        let (_, end) = try startAndWait(dir, timeout: 0.5)
        checkEqual(end, .timedOut)
    }
}

func signInWithoutGhThrowsMissing() {
    withTempDir { dir in
        do {
            _ = try ghRunner(dir).start(signInArgs, timeout: 1, onOutput: { _ in }, completion: { _ in })
            check(false, "expected a missing gh")
        } catch let error as GhError {
            checkEqual(error.kind, .missing)
        }
    }
}

let signInSuites: [(String, () -> Void)] = [
    ("deviceCodeIsParsed", deviceCodeIsParsed),
    ("signInLeavesGitProtocolAlone", signInLeavesGitProtocolAlone),
    ("signInSucceeds", signInSucceeds),
    ("signInFailureCarriesMessage", signInFailureCarriesMessage),
    ("signInCanBeCancelled", signInCanBeCancelled),
    ("signInTimesOut", signInTimesOut),
    ("signInWithoutGhThrowsMissing", signInWithoutGhThrowsMissing),
]
