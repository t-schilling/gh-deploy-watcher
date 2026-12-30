# Native macOS app Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A native SwiftUI menu bar app under `app/` that replaces the SwiftBar plugin with feature parity, the A1 cat logo, and the same `config.json`.

**Architecture:** SwiftPM package with three targets, following `../remap`: `WatcherCore` (pure logic, `gh` runner, poller, the state engine that decides notifications, JSON persistence; no AppKit/SwiftUI), `WatcherChecks` (an executable that runs the checks, because there is no XCTest without Xcode), and `GhDeployWatcher` (a thin SwiftUI/AppKit layer: store, panel, settings, notifications, icon). Almost all behavior lives in `WatcherCore`, so the checks can test it.

**Tech Stack:** Swift 6.3 toolchain (language mode v5), SwiftUI `MenuBarExtra(.window)`, AppKit, `UserNotifications`, `ServiceManagement`, the `gh` CLI via `Process`. Command Line Tools only, no Xcode.

**Spec:** `docs/superpowers/specs/2026-12-30-native-mac-app-design.md`. The Python sources (`gh_deploy_watcher/`) and tests (`tests/`) are the behavioral reference for every port.

## Global Constraints

- `app/Package.swift`: `swift-tools-version:6.0`, `platforms: [.macOS(.v14)]`, every target uses `swiftSettings: [.swiftLanguageMode(.v5)]`.
- Bundle id `local.gh-deploy-watcher`; app `GH Deploy Watcher.app`; executable `GhDeployWatcher`; `LSUIElement` true; `LSMinimumSystemVersion` 14.0.
- Signing identity name `GH Deploy Watcher Local`; ad-hoc fallback warns that notifications may not work.
- Config dir: `$GH_DEPLOY_WATCHER_HOME`, otherwise `~/.config/gh-deploy-watcher`. Files: `config.json` (shared with the plugin, same schema) and `app-state.json` (app only). Both written atomically (temp file in the same dir + rename) with mode `0600`.
- `gh`: PATH = inherited PATH + `/opt/homebrew/bin` + `/usr/local/bin`; 30 s timeout per call; never read or store a token.
- Polling interval options 60, 120, 300 s (default 60, minimum 60). Poll concurrency 4. `notified` is capped at the last 200 keys.
- Notify key `"<runId>:<attempt>"`. Failed conclusions: `failure`, `timed_out`, `startup_failure`.
- State colors: prd failed `#e5484d`, dev failed `#f76b15`, running `#ffc53d`, ok `#30a46c`, paused/error `#8b8d98`; eyes and nose `#16171b`; lens white at 62 % opacity.
- PRD re-run confirmation text: `Re-run failed jobs of run <id> in <owner/repo>? This redeploys to production.`, Cancel is the default button.
- Notification title `Deploy failed: <label>`, body `<owner/repo> · <ref>`, action `Open run`.
- Standard native controls only. `docs/design/mockup-glass.html` is not a reference.

## Review Focus

1. `gh` missing or not logged in on first launch: the panel shows the fix (`gh` not found / run `gh auth login`), the icon is gray, nothing crashes (Task 4 `classifyErrorKinds`, `missingGhIsMissingKind`; Task 5 `allGlobalErrorsSetGlobalError`).
2. `config.json` broken or edited by hand while the app runs: the panel shows the validation message, other UI keeps working, Settings refuses to overwrite it (Task 3 `invalidConfigMessages`; Task 7 manual step).
3. A workflow file renamed or deleted in the repo (HTTP 404): only that row shows the error, the rest keep updating (Task 5 `notFoundStoredPerKey`).
4. Hostile or odd text from GitHub (control characters, `|`, bidi marks, very long titles): cleaned before display and storage, refs cut at 30 characters (Task 2 `cleanStripsControls`, `runRefTruncates`).
5. Sleep/wake and clock skew: a run whose `created_at` is in the future shows `0s`; waking triggers exactly one pass, never overlapping (Task 2 `ageTextFutureIsZero`; Task 6 `passesNeverOverlap`).

---

### Task 1: Scaffold the package, checks harness and build scripts

**Files:**
- Create: `app/Package.swift`, `app/Sources/WatcherCore/Version.swift`, `app/Sources/WatcherChecks/main.swift`, `app/Sources/WatcherChecks/Harness.swift`, `app/Sources/GhDeployWatcher/App.swift`, `app/Resources/Info.plist`, `app/scripts/build-app.sh`, `app/scripts/make-cert.sh`, `app/scripts/signing-key.swift`, `app/README.md`
- Modify: `.gitignore` (add `.superpowers/`)

**Interfaces:**
- Produces: `check(_ cond: Bool, _ msg: @autoclosure () -> String)` and `checkEqual<T: Equatable>(_ a: T, _ b: T)` in `Harness.swift` (same shape as `remap/Sources/RemapChecks/main.swift`); `let suites: [(String, () -> Void)]` in `main.swift`, which later tasks extend; async checks run through `runAsync(_ body: @escaping () async -> Void)`, which blocks on a semaphore. `WatcherCore.version: String = "0.1.0"`.

- [ ] **Step 1:** Write `Package.swift` with products `WatcherCore` (library), `WatcherChecks` and `GhDeployWatcher` (executables, both depending on `WatcherCore`).
- [ ] **Step 2:** Write the harness and one suite `versionIsSet` checking `WatcherCore.version == "0.1.0"`. `main.swift` prints `checks ok (<n> suites)` and exits 0, or prints each failure and exits 1.
- [ ] **Step 3:** Run `cd app && swift run WatcherChecks`. Expected: `checks ok (1 suites)`.
- [ ] **Step 4:** `App.swift`: `@main struct GhDeployWatcherApp: App` with a `MenuBarExtra` labelled with the SF Symbol `magnifyingglass` (placeholder until Task 7) and a `Text("GH Deploy Watcher")` plus a Quit button, `.menuBarExtraStyle(.window)`.
- [ ] **Step 5:** Copy `make-cert.sh` and `signing-key.swift` from `../remap/scripts/` and rename the identity to `GH Deploy Watcher Local` (env override `GHDW_CERT_NAME`). Write `build-app.sh` on the model of Remap's: release build, bundle in `app/.build/bundle/GH Deploy Watcher.app`, `Info.plist` copied, signed with `--options runtime --identifier local.gh-deploy-watcher`. It installs to `/Applications` only with `--install` (quitting a running `GhDeployWatcher` first). `--check` runs `swift run WatcherChecks` and stops. Icon steps come in Task 9.
- [ ] **Step 6:** Run `bash app/scripts/build-app.sh`, then `codesign -dv "app/.build/bundle/GH Deploy Watcher.app" 2>&1 | grep Identifier`. Expected: `Identifier=local.gh-deploy-watcher`. Open the app: a magnifying glass appears in the menu bar and there is no Dock icon.
- [ ] **Step 7:** `app/README.md`: prerequisites (Command Line Tools, `gh`), `make-cert.sh` once, `build-app.sh [--install|--check]`.
- [ ] **Step 8:** Commit: `feat(app): scaffold native app package, checks and build scripts`.

### Task 2: Model and Selection

**Files:**
- Create: `app/Sources/WatcherCore/Model.swift`, `app/Sources/WatcherCore/Selection.swift`, `app/Sources/WatcherChecks/ModelChecks.swift`, `app/Sources/WatcherChecks/SelectionChecks.swift`

**Interfaces:**
- Produces:
  - `struct Run: Codable, Equatable { id: Int; status: String; conclusion: String?; createdAt: String; title: String; url: String; branch: String; attempt: Int }` with `var notifyKey: String`.
  - `enum RunClass: String { case none, running, success, failed, cancelled, skipped, unknown }`, `func classify(_ run: Run?) -> RunClass`.
  - `enum Env: String, Codable { case prd, dev }`, `enum Filter: String, Codable, CaseIterable { case both, prd, dev }`, `func envVisible(_ env: Env, _ filter: Filter) -> Bool`.
  - `enum OverallState { case paused, error, prdFailed, devFailed, running, ok }`, `func overallState(_ items: [(Env, RunClass?)], polling: Bool, error: String?) -> OverallState`, where `nil` means an error entry.
  - `func ageText(_ createdAt: String, now: Date) -> String`, `func runRef(_ title: String) -> String`, `func workflowKey(repo: String, file: String) -> String`, `func parseAttempt(_ v: Any?) -> Int`.
  - `struct WorkflowInfo: Equatable { name: String; path: String; state: String }`, `func clean(_ s: String) -> String`, `func suggest(_ w: WorkflowInfo) -> (Env, String)`, `func preselect(_ ws: [WorkflowInfo]) -> [WorkflowInfo]`.

- [ ] **Step 1:** Port every case in `tests/test_model.py` and `tests/test_selection.py` into checks with the same values, as suites named after the Python test methods. Add `ageTextFutureIsZero` (`created_at` 1 h after `now` gives `"0s"`), `runRefTruncates` (a 50-character title with no PR gives its first 30 characters; `"Merge pull request #13 from acme/fix"` gives `"#13"`), and `cleanStripsControls` (`clean("a\u{1b}[0m\tb | c\u{202e}  d\r\n") == "a[0mb c d"`).
- [ ] **Step 2:** Run `swift run WatcherChecks`. Expected: it fails to compile (the symbols are missing).
- [ ] **Step 3:** Implement `Model.swift` and `Selection.swift` as line-for-line ports of `model.py` and `selection.py`. `clean` drops Unicode general category C (`Cc`, `Cf`, `Cs`, `Co`, `Cn`) and `|`, then collapses whitespace.
- [ ] **Step 4:** Run the checks. Expected: `checks ok`.
- [ ] **Step 5:** Commit: `feat(app): port status model and workflow selection`.

### Task 3: Config and app-state persistence

**Files:**
- Create: `app/Sources/WatcherCore/Config.swift`, `app/Sources/WatcherCore/AppState.swift`, `app/Sources/WatcherCore/AtomicFile.swift`, `app/Sources/WatcherChecks/ConfigChecks.swift`, `app/Sources/WatcherChecks/AppStateChecks.swift`

**Interfaces:**
- Consumes: `Env`, `Filter`, `Run`, `clean` (Task 2).
- Produces:
  - `struct Workflow: Equatable { file: String; env: Env; label: String }`, `struct RepoConfig: Equatable { repo: String; workflows: [Workflow] }`, `struct Config: Equatable { repos: [RepoConfig] }`.
  - `struct ConfigError: Error, Equatable { message: String }`.
  - `func configDir(env: [String: String] = ProcessInfo.processInfo.environment) -> URL`.
  - `func parseConfig(_ json: Any) throws -> Config`, `func loadConfig(at: URL) throws -> Config` (a missing file gives an empty config), `func saveConfig(_ c: Config, at: URL) throws`.
  - `func validWorkflowFile(_ f: String) -> Bool`, the rule from `ui_api._build_config`: a basename, `clean(f) == f`, not starting with `-` or `.`, ending in `.yml` or `.yaml`.
  - `enum Entry: Codable, Equatable { case run(Run), none, error(String) }`.
  - `struct AppState: Codable, Equatable { var polling = false; var filter: Filter = .both; var interval = 60; var collapsed: [String] = []; var notified: [String] = []; var seen: [String] = []; var last: [String: Entry] = [:]; var lastPoll: Double? }`.
  - `func loadAppState(at: URL) -> AppState` (missing or corrupt gives a default, never throws), `func saveAppState(_ s: AppState, at: URL) throws`.
  - `func writeAtomically(_ data: Data, to: URL) throws` (temp file in the same dir, mode 0600, rename).

- [ ] **Step 1:** Checks: port every case of `tests/test_config.py`, keeping the exact error messages as `ConfigError.message`. Add these suites:
  - `invalidConfigMessages`: bad JSON, a non-object, a bad repo, a bad env and a duplicate each give the Python message.
  - `saveRoundTripAndMode`: save then load gives an equal value, the file mode is `0o600`, and the JSON keys are `repos/repo/workflows/file/env/label`.
  - `configDirHonorsEnv`.
  - `validWorkflowFileRules`: `deploy.yaml` true; `.x.yml`, `-a.yml`, `a/b.yml` and `a.txt` false.
  - `appStateCorruptGivesDefault`.
  - `appStateRoundTrip`.

  Use a temp dir from `FileManager.default.temporaryDirectory`.
- [ ] **Step 2:** Run the checks. Expected: they fail to compile.
- [ ] **Step 3:** Implement. Parse config with `JSONSerialization`, so the messages can match `config.py`. A missing `label` defaults to `file`.
- [ ] **Step 4:** Run the checks. Expected: `checks ok`.
- [ ] **Step 5:** Commit: `feat(app): config and app state persistence`.

### Task 4: GitHub access through `gh`

**Files:**
- Create: `app/Sources/WatcherCore/GitHub.swift`, `app/Sources/WatcherChecks/GitHubChecks.swift`

**Interfaces:**
- Consumes: `Run`, `parseAttempt`, `WorkflowInfo` (Task 2).
- Produces:
  - `enum GhErrorKind: String { case notFound = "not_found", auth, rateLimit = "rate_limit", network, missing, other }`, `struct GhError: Error, Equatable { kind: GhErrorKind; message: String }`, `func classifyError(_ stderr: String) -> GhErrorKind`.
  - `protocol GhRunner: Sendable { func run(_ args: [String]) throws -> String }`, `struct ProcessGhRunner: GhRunner` (PATH and timeout from Global Constraints; launch failure gives `.missing`, timeout gives `.network`).
  - `func latestRunArgs(repo: String, file: String) -> [String]` returns `["api", "repos/<repo>/actions/workflows/<file percent-encoded for a path segment>/runs?per_page=1"]`.
  - `func latestRun(repo:file:runner:) throws -> Run?`, which parses `{"workflow_runs":[{id,status,conclusion,created_at,display_title,html_url,head_branch,run_attempt}]}`; an empty array gives `nil`, bad JSON gives `GhError(.other, "unexpected gh output: …")`.
  - `func rerunFailedArgs(repo: String, runId: Int) -> [String]` returns `["run","rerun","<id>","--failed","--repo","<repo>"]`, and `func rerunFailed(...) throws`.
  - `listRepos(runner:) throws -> [String]`, `listWorkflows(repo:runner:) throws -> [WorkflowInfo]`, `authOK(runner:) -> Bool`, `currentLogin(runner:) throws -> String`, all with the same arguments as `github.py`.
  - `func validRepoName(_ s: String) -> Bool` (the `_REPO_RE` rule from `actions.py`).

- [ ] **Step 1:** Checks with a `FakeRunner` that records args and returns canned output or throws. Port `tests/test_github.py` (`classifyErrorKinds` and the `listRepos` / `listWorkflows` parsing). Add these suites:
  - `latestRunArgsSingleCall`: the exact args above, for `acme/api` and `deploy-prd-eu.yaml`.
  - `latestRunParses`: inline JSON with the run from `tests/fixtures/run_list_failure.json` translated to the REST field names; `attempt` defaults to 1 when `run_attempt` is absent.
  - `latestRunEmptyIsNil`.
  - `latestRunBadJsonIsOther`.
  - `missingGhIsMissingKind`: `ProcessGhRunner` with PATH pointing at an empty temp dir and no fallback dirs (inject the extra dirs as an init parameter) throws `.missing`.
- [ ] **Step 2:** Run the checks. Expected: they fail to compile.
- [ ] **Step 3:** Implement. Read the `Process` stdout and stderr on background threads before `waitUntilExit`, so large output cannot deadlock.
- [ ] **Step 4:** Run the checks. Expected: `checks ok`. Then a manual smoke test: a temporary `swift run` snippet or a check guarded by `GHDW_LIVE=1` that calls `latestRun` on one real configured workflow returns a `Run`.
- [ ] **Step 5:** Commit: `feat(app): gh access with one call per workflow`.

### Task 5: Poller and state engine (notification rules)

**Files:**
- Create: `app/Sources/WatcherCore/Poller.swift`, `app/Sources/WatcherCore/Engine.swift`, `app/Sources/WatcherChecks/PollerChecks.swift`, `app/Sources/WatcherChecks/EngineChecks.swift`

**Interfaces:**
- Consumes: Tasks 2–4.
- Produces:
  - `struct WorkflowRef: Equatable, Sendable { repo: String; file: String; env: Env; label: String; var key: String }`.
  - `struct PollPass: Equatable { results: [String: Entry]; globalError: String?; attempted: Int }`.
  - `func poll(_ refs: [WorkflowRef], runner: GhRunner, concurrency: Int = 4) async -> PollPass`. `.notFound` gives `.error(msg)`; `nil` gives `.none`; other errors give no entry (keep the last good one); `globalError` is the first message when every attempted call failed with `auth`, `missing`, `network` or `rate_limit`.
  - `struct FailureNotice: Equatable { key: String; repo: String; label: String; run: Run }`.
  - `struct Engine { var state: AppState }` with:
    - `func visibleRefs(_ c: Config) -> [WorkflowRef]`;
    - `mutating func apply(_ p: PollPass, config: Config, now: Double, baseline: Bool) -> [FailureNotice]`;
    - `mutating func setFilter(_ f: Filter, config: Config) -> Bool` (true when a workflow became visible);
    - `mutating func configChanged(_ c: Config)`;
    - `mutating func toggle(_ repo: String, config: Config)`;
    - `func overall(_ c: Config, error: String?) -> OverallState`;
    - `func summary(repo: RepoConfig) -> String`;
    - `static func callsPerHour(visible: Int, interval: Int) -> Int`, which is `visible * 3600 / interval`.

Rules for `apply`, from the spec's notification table:
- A failed `.run(r)` whose `notifyKey` is not in `notified` is added to `notified`. It also becomes a notice only when `!baseline && seen.contains(key)`.
- Then every key in `results` joins `seen`; `last` is merged and `lastPoll = now`; `notified` is trimmed to the last 200.
- `setFilter` removes now-hidden keys from `seen`. `configChanged` removes from `seen` and `last` the keys no longer configured, and prunes `collapsed` to configured repos only when the config is non-empty (`_prune_collapsed`).

- [ ] **Step 1:** Checks for `poll` with the `FakeRunner`:
  - `notFoundStoredPerKey`: one 404 and one success give one error entry and one run.
  - `otherErrorKeepsNoEntry`.
  - `allGlobalErrorsSetGlobalError`: every call is `auth`, so `globalError` is set.
  - `mixedGlobalErrorsNoGlobalError`.
  - `hiddenEnvNotPolled`: with filter `prd`, a dev ref is never requested; assert on the recorded args via `visibleRefs`.
- [ ] **Step 2:** Engine checks, one per row of the spec's notification table:
  - `baselineIsSilent`;
  - `relaunchNotifiesNewFailure`: a persisted state with the key in `seen`, then a new failed run, gives one notice;
  - `newlyVisibleIsSilent`;
  - `newlyAddedWorkflowIsSilent`;
  - `newAttemptNotifiesOnce`: attempt 2 of the same run gives a notice; applying again gives none;
  - `notifiedCappedAt200`.

  Also port `tests/test_render.py` `_summary` cases as `summaryText` (`🟢 4/4`, `🔴 1 failed · 🟢 3`, `no workflows in this view`), the overall-state precedence cases, the `collapsed` prune cases from `tests/test_actions.py` (`toggle` keeps the toggled repo; an empty config does not wipe the list), and `callsPerHour(visible: 28, interval: 60) == 1680`.
- [ ] **Step 3:** Run the checks. Expected: they fail to compile.
- [ ] **Step 4:** Implement. `poll` uses a `TaskGroup`, with at most `concurrency` children in flight, calling the synchronous runner inside `Task.detached`.
- [ ] **Step 5:** Run the checks. Expected: `checks ok`.
- [ ] **Step 6:** Commit: `feat(app): poller and notification engine`.

### Task 6: App store, timer, notifications and re-run

**Files:**
- Create: `app/Sources/GhDeployWatcher/WatcherStore.swift`, `app/Sources/GhDeployWatcher/Notifier.swift`, `app/Sources/GhDeployWatcher/Confirm.swift`, `app/Sources/WatcherCore/PassGate.swift`, `app/Sources/WatcherChecks/PassGateChecks.swift`

**Interfaces:**
- Consumes: Tasks 3–5.
- Produces:
  - `final class PassGate` in Core: `func tryBegin() -> Bool`, `func end()`. A begin while a pass is running returns false, so the trigger is dropped.
  - `@MainActor @Observable final class WatcherStore` with:
    - properties `config: Config`, `configError: String?`, `engine: Engine`, `globalError: String?`, `isPolling: Bool` (a pass is running), `ghLogin: String?`;
    - methods `start()`, `stop()`, `pollNow()`, `setFilter(_:)`, `toggle(_:)`, `setInterval(_:)`, `rerun(_ ref: WorkflowRef, _ run: Run)`, `open(_ run: Run)`, `reloadConfig()`, `save(_ c: Config) throws`.
  - `protocol Notifying { func requestAuthorization(); func deployFailed(_ n: FailureNotice); func rerunFailed(_ message: String) }`, `final class UserNotifier: NSObject, Notifying, UNUserNotificationCenterDelegate`.
  - `func confirmProductionRerun(repo: String, runId: Int) -> Bool` (an `NSAlert` with the Global Constraints text; Cancel is the first and default button).

- [ ] **Step 1:** Check `passesNeverOverlap`: `tryBegin` is true, a second `tryBegin` is false, after `end()` it is true again. Run the checks; expected to fail to compile. Implement `PassGate` with an `NSLock`. Run the checks; expected `checks ok`.
- [ ] **Step 2:** Implement `WatcherStore`:
  - Load config and state at init. If polling was on, run a non-baseline pass.
  - Timer: a `Task` loop that sleeps `interval` seconds while `polling`.
  - `start()` sets `polling = true`, asks for notification permission and runs a baseline pass.
  - Each pass goes `PassGate` → `poll(engine.visibleRefs)` → `engine.apply`. Save `app-state.json` before calling `deployFailed` for each notice.
  - `setFilter` polls only when it returns true. `toggle` saves without polling.
  - Wake: `NSWorkspace.didWakeNotification` → `pollNow()` if polling.
  - `config.json` changes: a `DispatchSource` file-system watch on the config dir, plus a reload when the panel opens, calls `reloadConfig()` → `engine.configChanged`. A `ConfigError` sets `configError` and keeps the last good config.
  - `save(_:)` refuses while `configError != nil`, unless called through the explicit reset in Task 8.
- [ ] **Step 3:** `rerun`: validate with `validRepoName`. For `.prd`, call `confirmProductionRerun` first. Run `rerunFailed` off the main actor. On `GhError`, call `rerunFailed(message)`. On success, poll only that repo's visible refs.
- [ ] **Step 4:** `UserNotifier`: a category with an `Open run` action, and `userInfo["url"]` set to the run URL. A tap or the action opens the URL with `NSWorkspace` (http/https only).
- [ ] **Step 5:** Manual verification: build with `build-app.sh`, start polling with a real config, and check that `~/.config/gh-deploy-watcher/app-state.json` fills `last` within 60 s. With `GH_DEPLOY_WATCHER_HOME` pointing at a temp dir whose config has a workflow that is already failing: no notification on start. Then rerun it to failure again (or use a fake config whose workflow fails twice): one notification with `Open run`.
- [ ] **Step 6:** Commit: `feat(app): store, polling timer, notifications and re-run`.

### Task 7: Panel and menu bar icon

**Files:**
- Create: `app/Sources/GhDeployWatcher/Logo.swift`, `app/Sources/GhDeployWatcher/PanelView.swift`, `app/Sources/GhDeployWatcher/RepoSection.swift`, `app/Sources/GhDeployWatcher/WorkflowRow.swift`
- Modify: `app/Sources/GhDeployWatcher/App.swift`

**Interfaces:**
- Consumes: `WatcherStore` (Task 6), `OverallState`, `Engine.summary` (Task 5).
- Produces:
  - `func logoImage(face: NSColor, outline: NSColor, size: CGFloat = 18) -> NSImage`, drawn from the paths in `docs/design/logo-a1.svg` on its 24×24 grid, non-template;
  - `func faceColor(_ s: OverallState) -> NSColor` (Global Constraints colors).

- [ ] **Step 1:** `Logo.swift`: port the SVG paths to `NSBezierPath`. The outline color is black in a light menu bar and white in a dark one, read from `NSApp.effectiveAppearance` and refreshed when it changes. Use the image as the `MenuBarExtra` label, with a `.help` tooltip giving the overall state in words.
- [ ] **Step 2:** `PanelView`, laid out like the spec's sketch:
  - header: a `Picker` (segmented: Both/PRD/DEV), Poll now (disabled while `isPolling`), and `Last poll` as `Ns/m/h/d ago` or `never`, the same rule as `render._last_poll`;
  - error line: `globalError`, or `configError` prefixed with `config.json:`;
  - a `RepoSection` per repo: the header toggles collapse; when collapsed it shows `▸ <repo>  <summary>`;
  - `WorkflowRow`: status dot, label, status word (`failed/running/ok/cancelled/skipped/unknown`, `no runs yet`, `error`), age and ref. Clicking opens the run. A `Re-run` button only when the class is `failed`. A per-row error message for `.error`;
  - empty state `No repos configured` with an `Open Settings…` button;
  - footer: Start/Stop polling, Settings…, Quit.
- [ ] **Step 3:** Manual verification with the real config:
  - the icon is green in both light and dark menu bars;
  - stop polling: the icon turns gray;
  - collapse a repo: the summary matches the Python text and no network call happens (watch `isPolling`);
  - set the filter to PRD: DEV rows disappear;
  - break `config.json` by hand: the panel shows the message within a few seconds and still works; fix it and the message goes away.
- [ ] **Step 4:** Commit: `feat(app): status panel and A1 menu bar icon`.

### Task 8: Settings window

**Files:**
- Create: `app/Sources/GhDeployWatcher/SettingsView.swift`, `app/Sources/GhDeployWatcher/ReposEditor.swift`, `app/Sources/GhDeployWatcher/AddRepoSheet.swift`, `app/Sources/GhDeployWatcher/GeneralTab.swift`
- Modify: `app/Sources/GhDeployWatcher/App.swift` (add a `Settings` scene; Open Settings uses `SettingsLink` / `openSettings`)

**Interfaces:**
- Consumes: `WatcherStore.save`, `listRepos`, `listWorkflows`, `suggest`, `preselect`, `clean`, `validWorkflowFile`, `Engine.callsPerHour`.

- [ ] **Step 1:** Repos tab:
  - It edits a draft copy of `config`: list repos and workflows, edit label (`TextField`) and env (`Picker`), remove a workflow or a repo.
  - Add repo: a sheet with a searchable list from `listRepos`. Then a list from `listWorkflows`: checked when in `preselect`, label and env prefilled from `suggest`, file set to the path's basename; workflows whose file fails `validWorkflowFile` are not offered.
  - Save calls `store.save(draft)` and shows any `ConfigError` message inline; Cancel discards.
  - When `configError` is set, the tab shows the error and a `Reset config…` button. It confirms, then saves an empty config.
- [ ] **Step 2:** General tab:
  - interval `Picker` (1 min / 2 min / 5 min);
  - `Launch at login` toggle with `SMAppService.mainApp` register/unregister, showing its status;
  - an `Estimated GitHub calls per hour: N` line with an orange warning above 2,500;
  - `Open config file` (`NSWorkspace.open` on `config.json`);
  - `gh` status: not found / not logged in (`run gh auth login`) / `Logged in as <login>`.
- [ ] **Step 3:** Manual verification:
  - add a repo through the sheet: the saved `config.json` matches the schema and the Python plugin still loads it (`./gh-deploy-watcher.1m.py` prints a menu with no error);
  - remove it again;
  - Launch at login toggles and survives a relaunch;
  - with 28 workflows at 1 min the estimate is 1,680.
- [ ] **Step 4:** Commit: `feat(app): settings window with repo editor and general options`.

### Task 9: App icon, README and end-to-end check

**Files:**
- Create: `app/scripts/render-icon.swift`, `app/Resources/AppIcon.svg` (the A1 logo with the ok face `#30a46c` on the dark rounded square from the mockup, gradient `#2b3350` to `#12151f`)
- Modify: `app/scripts/build-app.sh` (iconset → `iconutil` → `AppIcon.icns`; `CFBundleIconFile` = `AppIcon`), `app/README.md`, `README.md` (a short "Native app (beta)" section pointing to `app/README.md`)

- [ ] **Step 1:** Port `remap/scripts/render-icon.swift` (it renders an SVG through `NSImage`) and wire it into `build-app.sh`.
- [ ] **Step 2:** Run `bash app/scripts/build-app.sh --install`. Expected: the Finder shows the cat icon for `/Applications/GH Deploy Watcher.app`.
- [ ] **Step 3:** README: build and install, enabling Launch at login, and turning off the SwiftBar plugin once the app works (duplicate notifications, and both together exceed the GitHub rate limit).
- [ ] **Step 4:** End-to-end on the owner's machine, with the plugin stopped:
  - a full pass covers all 28 workflows within 60 s (check `lastPoll` and that every key in `last` has a timestamp from the pass);
  - a PRD re-run asks for confirmation and Cancel does nothing;
  - a DEV re-run runs directly;
  - after sleep and wake, one pass runs.
- [ ] **Step 5:** `swift run WatcherChecks` gives `checks ok`. Commit: `feat(app): app icon and docs`.
