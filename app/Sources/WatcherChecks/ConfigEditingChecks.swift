import Foundation
import WatcherCore

private func info(_ path: String) -> WorkflowInfo {
    WorkflowInfo(name: path, path: ".github/workflows/" + path, state: "active")
}

private func flow(_ file: String, _ label: String = "L", _ env: Env = .dev) -> Workflow {
    Workflow(file: file, env: env, label: label)
}

private let base = Config(repos: [RepoConfig(repo: "o/a", workflows: [flow("one.yml")])])

let configEditingSuites: [(String, () -> Void)] = [
    ("offerableSkipsConfiguredAndInvalidFiles", {
        let all = [info("one.yml"), info("two.yaml"), info("-x.yml"), info(".h.yml"),
                   WorkflowInfo(name: "Dependabot", path: "dynamic/dependabot/updates", state: "active")]
        checkEqual(offerableWorkflows(all, repo: "o/a", config: base), [info("two.yaml")])
        checkEqual(offerableWorkflows(all, repo: "o/b", config: base), [info("one.yml"), info("two.yaml")])
    }),
    ("addExtendsTheExistingRepoEntry", {
        var c = base
        c.add([flow("two.yml"), flow("one.yml", "again")], to: "o/a")
        checkEqual(c, Config(repos: [RepoConfig(repo: "o/a", workflows: [flow("one.yml"), flow("two.yml")])]))
        c.add([flow("one.yml")], to: "o/b")
        checkEqual(c.repos.map(\.repo), ["o/a", "o/b"])
        c.add([], to: "o/c")
        checkEqual(c.repos.count, 2)
    }),
    ("setWorkflowReplacesByRepoAndFile", {
        var c = base
        c.setWorkflow(flow("one.yml", "new", .prd), in: "o/a")
        checkEqual(c.workflow("one.yml", in: "o/a"), flow("one.yml", "new", .prd))
        c.setWorkflow(flow("gone.yml"), in: "o/a")
        checkEqual(c.repos[0].workflows.count, 1)
        checkEqual(c.workflow("one.yml", in: "o/b"), nil)
    }),
    ("removingTheLastWorkflowRemovesTheRepo", {
        var c = base
        c.add([flow("two.yml")], to: "o/a")
        c.removeWorkflow("one.yml", from: "o/a")
        checkEqual(c.repos[0].workflows, [flow("two.yml")])
        c.removeWorkflow("two.yml", from: "o/a")
        checkEqual(c, Config())
    }),
    ("cleaningLabelsFallsBackToTheFileStem", {
        let c = Config(repos: [RepoConfig(repo: "o/a", workflows: [
            flow("one.yml", " a |\u{202e} b "), flow("deploy-eu.yaml", " \u{1b} "),
        ])])
        checkEqual(c.cleaningLabels().repos[0].workflows.map(\.label), ["a b", "deploy-eu"])
    }),
]
