import WatcherCore

func passesNeverOverlap() {
    let gate = PassGate()
    check(gate.tryBegin(), "the first pass may begin")
    check(!gate.tryBegin(), "a second pass must not begin while one runs")
    gate.end()
    check(gate.tryBegin(), "a pass may begin after the previous one ended")
}

let passGateSuites: [(String, () -> Void)] = [
    ("passesNeverOverlap", passesNeverOverlap),
]
