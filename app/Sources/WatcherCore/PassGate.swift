import Foundation

/// Lets one poll pass run at a time: a trigger that arrives during a pass is dropped.
public final class PassGate: @unchecked Sendable {
    private let lock = NSLock()
    private var running = false

    public init() {}

    /// True if the caller may run a pass; it must then call `end()`.
    public func tryBegin() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if running { return false }
        running = true
        return true
    }

    public func end() {
        lock.lock()
        defer { lock.unlock() }
        running = false
    }
}
