import Foundation

var failures: [String] = []

func check(_ cond: Bool, _ msg: @autoclosure () -> String, file: StaticString = #fileID, line: UInt = #line) {
    if !cond { failures.append("\(file):\(line): \(msg())") }
}

func checkEqual<T: Equatable>(_ a: T, _ b: T, file: StaticString = #fileID, line: UInt = #line) {
    if a != b { failures.append("\(file):\(line): \(a) != \(b)") }
}

/// Runs an async check to completion from a synchronous suite. The body must not need the main
/// actor: the main thread is blocked while it runs.
func runAsync(_ body: @escaping () async -> Void) {
    let done = DispatchSemaphore(value: 0)
    Task.detached {
        await body()
        done.signal()
    }
    done.wait()
}
