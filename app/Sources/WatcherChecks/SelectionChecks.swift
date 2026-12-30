import Foundation
import WatcherCore

private let hostile = "PRD\u{1b}[2J\u{1b}]0;pwn\u{07} | Deploy\r\nto\u{202e} EU"

private func wf(_ name: String, _ path: String, state: String = "active") -> WorkflowInfo {
    WorkflowInfo(name: name, path: ".github/workflows/" + path, state: state)
}

private func noControls(_ text: String) -> Bool {
    let other: [Unicode.GeneralCategory] = [.control, .format, .surrogate, .privateUse, .unassigned]
    return text.unicodeScalars.allSatisfy { !other.contains($0.properties.generalCategory) }
}

let selectionSuites: [(String, () -> Void)] = [
    ("SuggestTests.test_mappings", {
        let cases: [(String, Env, String)] = [
            ("\u{1F680} PRD - Deploy to EU", .prd, "PRD · EU"),
            ("DEV - Deploy to MX", .dev, "DEV · MX"),
            ("Production - Deploy to US", .prd, "Production · US"),
            ("staging - deploy to eu", .dev, "staging · eu"),
            ("prod: Deploy", .prd, "prod · Deploy"),
            ("\u{1F525} Nightly build", .dev, "Nightly build"),
        ]
        for (name, env, label) in cases {
            let got = suggest(wf(name, "x.yaml"))
            check(got == (env, label), "\(name): \(got)")
        }
    }),
    ("suggestForSettingsPrefersPrd", {
        let cases: [(String, String, Env)] = [
            ("Deploy: Production Chile", "deploy.cl.yml", .prd),
            ("Deploy to prod-eu", "deploy-prod-eu.yml", .prd),
            ("Release", "deploy_PRD.yml", .prd),
            ("Deploy dev", "deploy-dev.yml", .dev),
            ("Reproduce bug", "reproduce.yml", .dev),
        ]
        for (name, file, env) in cases {
            let info = wf(name, file)
            let got = suggestForSettings(info)
            checkEqual(got.0, env)
            checkEqual(got.1, suggest(info).1)
        }
    }),
    ("PreselectTests.test_filters", {
        let a = wf("\u{1F680} PRD - Deploy to EU", "deploy-prd-eu.yaml")
        let old = wf("PRD - Deploy to EU", "deploy-prd-eu-old.yaml")
        let codeql = wf("CodeQL", "codeql.yaml")
        let dep = wf("Dependabot Updates", "deploy-dependabot.yaml")
        let off = wf("Deploy DEV", "deploy-dev.yaml", state: "disabled_manually")
        let pathOnly = wf("Release", "deploy-x.yaml")
        let lint = wf("Lint", "lint.yaml")
        checkEqual(preselect([a, old, codeql, dep, off, pathOnly, lint]), [a, pathOnly])
    }),
    ("SanitizeTests.test_clean", {
        checkEqual(clean("a\u{1b}[0m\tb | c\u{202e}  d\r\n"), "a[0mb c d")
    }),
    ("cleanStripsControls", {
        checkEqual(clean("a\u{1b}[0m\tb | c\u{202e}  d\r\n"), "a[0mb c d")
    }),
    ("SanitizeTests.test_suggest_label_clean", {
        let (env, label) = suggest(wf(hostile, "deploy-x.yaml"))
        checkEqual(env, .prd)
        check(noControls(label) && !label.contains("|"), "unclean label")
    }),
    ("SanitizeTests.test_empty_label_falls_back_to_file_stem", {
        let got = suggest(wf("\u{1F680}", "deploy-prd-eu.yaml"))
        check(got == (.dev, "deploy-prd-eu"), "\(got)")
        checkEqual(suggest(wf("\u{1b}\u{07}", "my\u{1b}flow.yml")).1, "myflow")
    }),
]
