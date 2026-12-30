import Foundation

// Signing in to GitHub through `gh auth login --web`, run without a terminal.
// Without a TTY gh asks nothing: it prints the one-time code and the URL, does not open a browser,
// and waits until the code is approved or expires.

/// No `--git-protocol`: gh would rewrite the user's git setting for the host.
public let signInArgs = ["auth", "login", "--web", "--hostname", "github.com"]
public let deviceURL = "https://github.com/login/device"
/// How long GitHub keeps a device code valid.
public let signInTimeout: TimeInterval = 15 * 60

public func signOutArgs(user: String) -> [String] {
    ["auth", "logout", "--hostname", "github.com", "--user", user]
}

private let deviceCodeRegex = try! NSRegularExpression(
    pattern: #"one-time code:\s*([A-Z0-9]{4}-[A-Z0-9]{4})"#)

/// The one-time code in gh's output so far, or `nil` if it has not been printed yet.
public func parseDeviceCode(_ output: String) -> String? {
    let range = NSRange(output.startIndex..., in: output)
    guard let match = deviceCodeRegex.firstMatch(in: output, range: range),
          let code = Range(match.range(at: 1), in: output) else { return nil }
    return String(output[code])
}

/// How a long-running `gh` call ended.
public enum LongRunEnd: Equatable, Sendable {
    case success
    case failure(GhError)
    case cancelled
    case timedOut
}

/// A running `gh` process that can be stopped.
public final class LongRun: @unchecked Sendable {
    private let process: Process
    private let lock = NSLock()
    private var stopReason: LongRunEnd?

    init(process: Process) {
        self.process = process
    }

    /// Stops the process; it then ends as `.cancelled`, unless it had already exited successfully.
    /// Sends the signal at once, so it is safe to call while the app quits.
    public func cancel() { stop(.cancelled) }

    func stop(_ reason: LongRunEnd) {
        let first: Bool = lock.withLock {
            guard stopReason == nil else { return false }
            stopReason = reason
            return true
        }
        guard first, process.isRunning else { return }
        process.terminate()
        let pid = process.processIdentifier
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [process] in
            if process.isRunning { kill(pid, SIGKILL) }
        }
    }

    var reason: LongRunEnd? { lock.withLock { stopReason } }
}

/// Collects a process's output as it arrives, from both pipes.
private final class OutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var text = ""

    func append(_ data: Data) -> String {
        lock.withLock {
            text += String(decoding: data, as: UTF8.self)
            return text
        }
    }

    var value: String { lock.withLock { text } }
}

extension ProcessGhRunner {
    /// Starts `gh args` without waiting for it. `onOutput` gets all output so far (stdout and
    /// stderr) each time more arrives; `completion` is called once, when the process has ended.
    /// Both are called on a background queue. Throws `GhError(.missing)` if gh cannot be run.
    public func start(_ args: [String], timeout: TimeInterval,
                      onOutput: @escaping @Sendable (String) -> Void,
                      completion: @escaping @Sendable (LongRunEnd) -> Void) throws -> LongRun {
        let process = try makeProcess(args)
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        let buffer = OutputBuffer()
        let reader = output.fileHandleForReading
        reader.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            onOutput(buffer.append(data))
        }
        let run = LongRun(process: process)
        process.terminationHandler = { process in
            let status = process.terminationStatus
            // Lets the reader deliver what was written just before the exit. Not a read to the
            // end: a child of gh may keep the pipe open long after gh is gone.
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
                reader.readabilityHandler = nil
                // A success that raced a cancel or the timeout still signed the user in.
                if status == 0 {
                    completion(.success)
                } else if let reason = run.reason {
                    completion(reason)
                } else {
                    let message = buffer.value.trimmingCharacters(in: .whitespacesAndNewlines)
                    completion(.failure(GhError(kind: classifyError(message), message: message)))
                }
            }
        }
        do {
            try process.run()
        } catch {
            // Neither handler will run: drop them, and what they hold.
            reader.readabilityHandler = nil
            process.terminationHandler = nil
            throw GhError(kind: .missing, message: "cannot run gh: \(error.localizedDescription)")
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { run.stop(.timedOut) }
        return run
    }
}
