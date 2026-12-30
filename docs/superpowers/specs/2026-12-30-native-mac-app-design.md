# Native macOS app for gh-deploy-watcher — design

Date: 2026-12-30 · Status: approved by the owner (after builder check)

## Intent

gh-deploy-watcher today is a SwiftBar plugin in Python. SwiftBar starts a fresh process every 60 s, so most of
the code exists to work around that: `state.json` with a file lock and a merge under lock, a 45 s throttle so a
menu redraw doesn't poll (#41/#42), and a local HTTP server with token/Host/Origin checks plus a WKWebView shell
just to show a settings window. The owner wants to stop depending on SwiftBar and have a tool that is more
flexible and useful: a real menu bar app whose UI can grow (history, richer actions, settings) without fighting a
text-menu format.

## Goals

1. A native macOS menu bar app (no SwiftBar, no Python, no fzf at runtime) with **feature parity** with the
   plugin as described in `README.md`:
   - menu bar status icon reflecting the overall state (prd failed > dev failed > error > running > ok; paused);
   - per-repo, per-workflow latest run: status, label, age, PR/commit ref; collapsible repos with a summary line;
   - `View` filter Both / PRD only / DEV only; hidden environments are **not polled**;
   - Start/Stop polling, Poll now, Last poll time;
   - Open run in the browser; Re-run failed jobs (PRD asks for confirmation, Cancel is the default; DEV doesn't);
   - notification `Deploy failed: <label>` once per run attempt; starting polling takes a baseline (existing
     failures don't notify);
   - add/remove repos and workflows, edit label and env, with the same suggestions/preselection as today
     (`selection.py`: `suggest`, `preselect`, `clean`).
2. Reads and writes the **same** `~/.config/gh-deploy-watcher/config.json` (same schema, same validation, honors
   `GH_DEPLOY_WATCHER_HOME`), so the user doesn't reconfigure anything.
3. The new logo (below) as the menu bar icon and app icon.
4. Small additions that come cheaply with a native app: configurable polling interval, launch at login,
   notification with an "Open run" action.

## Non-goals (this design)

- Retiring the Python plugin, `install.sh` or the web UI: done in a separate PR after the owner validates the app.
- Talking to the GitHub REST API directly (URLSession, ETags, tokens). v1 shells out to `gh`. A later move is
  possible behind the same interface.
- Run history, job logs, multiple accounts, faster polling while a deploy runs, global hotkey: later epics.
- Distribution to other people (notarization, Developer ID, Homebrew cask). It is built and installed locally.

## Anti-goals (failure even if it "works")

- Re-running a PRD workflow without an explicit confirmation.
- Storing or reading a GitHub token itself; all access goes through the user's `gh` login.
- Polling environments hidden by the filter, or polling when polling is stopped.
- Notifying the same run attempt twice, or notifying failures that existed when polling started.
- Writing `config.json` non-atomically or with permissions wider than `0600`, or corrupting a config the
  Python plugin can still read.

## Constraints

- The owner's machine has **only the Command Line Tools, not Xcode**: no `xcodebuild`, no XCTest. Swift 6.3,
  macOS 26 on arm64.
- Follow the pattern already proven in the owner's Remap app (`../remap`): SwiftPM package with a core library,
  a checks executable instead of XCTest, the app executable, `scripts/build-app.sh` that assembles and signs the
  `.app`, and `scripts/make-cert.sh` that creates a self-signed local code-signing identity once. A stably
  signed bundle with a fixed bundle ID is required for `UNUserNotificationCenter` and launch at login.
- A GUI app gets a minimal PATH: append `/opt/homebrew/bin` and `/usr/local/bin` after the inherited PATH when
  running `gh`, like `github.py` does.
- `gh` calls time out after 30 s each.

### Rate limit (from the builder check)

The owner's config has 7 repos and 28 workflows. `gh run list --workflow <file>` makes 2 REST calls (workflow
lookup + runs), about 56 per pass, about 3,360 per hour at 60 s, against a 5,000/hour limit shared with everything
else the owner does with `gh`. Decisions:

- `latestRun` calls `gh api "repos/<repo>/actions/workflows/<file>/runs?per_page=1"` (one call) and maps
  `id`, `status`, `conclusion`, `created_at`, `display_title`, `html_url`, `head_branch`, `run_attempt` to `Run`.
  Still through `gh`, no token handling. About 1,680 calls/hour at 60 s for the current config.
- The minimum interval is 60 s (no 30 s option).
- Settings shows the estimated calls per hour (visible workflows × 3600 / interval) and warns above 2,500.
- During validation the SwiftBar plugin is turned off once the app works; they are not run side by side for
  long (together they would exceed the limit).

## Approaches considered

1. **Native Swift app that shells out to `gh`** (chosen). Same auth model as today, no tokens, smallest change
   in behavior; the Python modules port almost line for line.
2. Native app on the GitHub REST API with URLSession (token from `gh auth token`, conditional requests). Better
   rate-limit behavior for fast polling, but adds token handling and a second code path for errors. Deferred.
3. Keep Python and wrap it in a native shell (the app calls the plugin). Keeps the SwiftBar-shaped complexity
   (state file, locks, server) that motivates the change. Rejected.

For the menu surface the owner chose a **free-form panel** (`MenuBarExtra` with `.window` style) over a classic
`NSMenu`, because it leaves room to grow.

## Decided by the owner

- Swift native app, GitHub access via the `gh` CLI.
- Panel (popover-style window) instead of a classic menu.
- Lives in this repo under `app/`; the plugin keeps working until the app is validated.
- Logo "A1 · Lupa de vidrio": an original cat (not GitHub's Octocat, which may not be modified) wearing a
  magnifier as a monocle; the **face fill** takes the state color, the glass lens stays neutral and translucent.
  Reference artwork: `docs/design/logo-a1.svg`.

## Design

### Repository layout

```
app/
  Package.swift                 # swift-tools-version 6.0, platforms .macOS(.v14)
  Sources/WatcherCore/          # pure logic + gh runner, no AppKit/SwiftUI
  Sources/WatcherChecks/        # executable: runs all checks, exit 0/1 (no XCTest)
  Sources/GhDeployWatcher/      # the app: SwiftUI + AppKit glue
  Resources/Info.plist          # LSUIElement = true, bundle id, version
  Resources/AppIcon.icns        # generated by scripts/render-icon.swift
  scripts/build-app.sh          # swift build -c release, assemble .app, sign, optional --install
  scripts/make-cert.sh          # one-time self-signed identity "GH Deploy Watcher Local"
  scripts/render-icon.swift     # draws the logo into the .icns sizes
  README.md
```

### WatcherCore (ports of the Python modules)

| Python | Swift | Notes |
|---|---|---|
| `model.py` | `Model.swift` | `Run`, `classify`, `overallState`, `newFailures`, `ageText`, `runRef`, `workflowKey`, `notifyKey` = `"<id>:<attempt>"` |
| `github.py` | `GitHub.swift` | `GhRunner` protocol (`run(args) throws -> String`), `ProcessGhRunner`, `GhError(kind, message)` with the same `classifyError` rules; `latestRun`, `rerunFailed`, `listRepos`, `listWorkflows`, `authOK`; same `gh` arguments as today except `latestRun` (see Rate limit) |
| `config.py` | `Config.swift` | same schema and validation messages, `configDir()` honoring `GH_DEPLOY_WATCHER_HOME`, atomic save mode `0600` |
| `selection.py` | `Selection.swift` | `clean`, `suggest`, `preselect` |
| `actions.poll` | `Poller.swift` | one poll pass: visible workflows only, per-key result or error, global error when every attempted call failed with a global kind (`auth`, `missing`, `network`, `rate_limit`, where `HTTP 401` / `Bad credentials` count as `auth`) or when no attempted call produced any result (first message shown), `not_found` stored per key, other errors keep the last good entry; baseline mode |

`WatcherChecks` ports the behavior covered by `tests/test_model.py`, `test_github.py`, `test_config.py`,
`test_selection.py` and the poll parts of `test_actions.py`, using a fake `GhRunner` and the JSON fixtures in
`tests/fixtures/`. The Python tests are the spec.

### App state and persistence

- One `@Observable` `WatcherStore` on the main actor holds config, results per workflow key, polling flag,
  filter, collapsed repos, last poll time, current global error, and the notified set.
- Persisted to `~/.config/gh-deploy-watcher/app-state.json` (separate from the plugin's `state.json`, so both
  can run side by side during validation without lock contention): `polling`, `filter`, `collapsed`,
  `notified` (capped at 200, like today), `interval`, and the last results so the panel shows something at
  launch. Written atomically after each change; no file lock is needed because there is one process.
- `config.json` is reloaded when the panel opens and when the file changes on disk (the user can still edit it
  by hand or with the terminal wizard).

### Polling

- A timer in the store fires every `interval` seconds while polling is on; default 60 s, options 60 s,
  2 min, 5 min. Poll now triggers one pass immediately. Passes never overlap: a trigger during a pass is dropped.
- `gh` calls within a pass run with bounded concurrency (builder picks the bound, around 4) off the main actor.
- Start polling runs a baseline pass. Changing the filter re-polls only if new environments became visible.
- Collapsing a repo or changing the filter never triggers network calls by itself; the UI just re-renders.

### Menu bar icon

- Drawn in code from the same geometry as `docs/design/logo-a1.svg`, at 18 pt, as a **non-template** image
  (it has color). Face color by overall state: prd failed `#e5484d`, dev failed `#f76b15`, running `#ffc53d`,
  ok `#30a46c`, paused or error `#8b8d98`. Eyes and nose always `#16171b`; the lens is white at 62% opacity.
- The outline and handle follow the menu bar appearance (dark in a light bar, light in a dark bar); the image
  is redrawn when the status item's effective appearance changes.
- The plugin's `GH` text title goes away; the icon alone is the indicator. The tooltip states the overall state.

### Panel (`MenuBarExtra`, `.window` style)

```
┌──────────────────────────────────────────┐
│ [Both|PRD|DEV]        ⟳ Poll now   2m ago │
│ ⚠ gh is not logged in — run gh auth login │  (only when there is a global error)
│ ▾ acme/api                                │
│   ● PRD · EU   failed   12m   #482  [Re-run] │
│   ● DEV · EU   ok        3h   fix: login     │
│ ▸ acme/web    🔴 1 failed · 🟢 3           │
├──────────────────────────────────────────┤
│ ⏸ Stop polling     ⚙ Settings…     Quit   │
└──────────────────────────────────────────┘
```

- Rows show status dot, label, status word, age, ref; clicking a row opens the run in the default browser.
- `Re-run` appears only on failed runs. PRD shows an `NSAlert` ("Re-run failed jobs of run N in owner/repo?
  This redeploys to production."), Cancel default. After a re-run, that repo is polled again.
- Collapsed repo summary follows the filter, same text as today (`🔴 1 failed · 🟢 3`, or `🟢 4/4`).
- No repos configured: an empty state with a button to open Settings.
- Per-workflow `not_found` errors show inline on that row.

### Notifications

Which failures notify (decided by the owner):

| Situation | Notifies? |
|---|---|
| Start polling (baseline) | no, existing failures are recorded as notified |
| App launch or login, or wake from sleep, with polling on | yes, for failures not in the persisted `notified` set (catches a PRD failure that happened overnight; same as the plugin) |
| Filter change makes a hidden environment visible | no: the first result for a newly visible workflow is a silent baseline |
| A workflow newly added to the config | no: its first result is a silent baseline |
| A new run or a new attempt failing afterwards | yes, once per `<id>:<attempt>` |

The last two silent cases differ from the plugin. Implementation: the store tracks which workflow keys have had a
result since they became visible/configured; a key's first result after that only seeds `notified`.

- `UNUserNotificationCenter`; permission requested the first time polling starts.
- `Deploy failed: <label>`, body `<owner/repo> · <ref>`, with an `Open run` action; clicking the notification
  also opens the run. Same once-per-attempt and baseline rules; a run's notify key is recorded before the
  notification is sent so it is sent at most once.
- `Re-run failed` notification with `gh`'s message when a re-run fails.

### Look

Standard native SwiftUI/AppKit controls in the panel and Settings (on macOS 26 they get the system glass look by
default). `docs/design/mockup-glass.html` belongs to the old web window and is **not** a reference for the app.

### Settings window (SwiftUI `Settings` scene or a regular window)

- **Repos:** list configured repos and workflows; add a repo from a searchable list (`listRepos`), then pick
  workflows from `listWorkflows` with `preselect` checked and `suggest` filling label and env; edit label and
  env; remove workflows or repos. Save writes `config.json` atomically; Cancel discards. Same validation as
  `config.py`. All text from GitHub passes through `clean`.
- **General:** polling interval, launch at login (`SMAppService.mainApp`), "Open config file", and a `gh`
  status line (found / logged in as `<login>` / not logged in, with the command to fix it).

### Errors

Same categories as today. `missing`: panel says `gh` was not found and where it was looked for. `auth`: says to
run `gh auth login`. `network` / `rate_limit`: keep the last results, show the error line, icon gray. A broken
`config.json` shows its validation message in the panel and Settings refuses to overwrite it until fixed or
explicitly reset.

### Build, install, run

- `app/scripts/make-cert.sh` once; `app/scripts/build-app.sh` builds release, assembles
  `build/GH Deploy Watcher.app`, signs with the local identity (falls back to ad-hoc with a warning that
  notifications may not work), and with `--install` copies it to `/Applications`.
- `app/scripts/build-app.sh --check` (or `swift run WatcherChecks`) runs the checks.
- README section for the app: build, install, enable launch at login, and turning off the SwiftBar plugin once
  the app works (both running means duplicate notifications and exceeds the rate limit).

## Delivery (one GitHub issue each, under one epic)

1. Scaffold: package, three targets, Info.plist, cert and build scripts, empty menu bar item with the logo.
2. Core: Model, GitHub, Config, Selection, Poller ported, with WatcherChecks covering them.
3. Store and polling: WatcherStore, persistence, timer, baseline, notifications, re-run with confirmation.
4. Panel: the UI above, icon states, empty and error states.
5. Settings: repos editor and General tab, launch at login.
6. App icon, README, end-to-end check on the owner's machine side by side with the plugin.

## Left to the builder

Exact SwiftUI view structure, concurrency bound, file-watching mechanism, the check runner's shape, wording of
secondary UI text, and the `.icns` rendering approach.
