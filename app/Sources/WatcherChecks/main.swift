import Foundation
import WatcherCore

func versionIsSet() {
    checkEqual(WatcherCore.version, "0.1.0")
}

let suites: [(String, () -> Void)] = [
    ("versionIsSet", versionIsSet),
] + modelSuites + selectionSuites + configSuites + appStateSuites + githubSuites
    + pollerSuites + engineSuites + passGateSuites + configEditingSuites + signInSuites + scheduleSuites

for (name, suite) in suites {
    let before = failures.count
    suite()
    if failures.count > before { print("FAIL \(name)") }
}

if failures.isEmpty {
    print("checks ok (\(suites.count) suites)")
    exit(0)
}
failures.forEach { print($0) }
exit(1)
