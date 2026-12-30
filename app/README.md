# GH Deploy Watcher: development

For installing and using the app, see the [README](../README.md) at the root. This page is for working
on the code.

## Layout

SwiftPM package with `swift-tools-version:6.0`, macOS 14, Swift 5 language mode. It builds with the
Command Line Tools only. XCTest is not available there, so `WatcherChecks` takes its place.

- `Sources/WatcherCore`: pure logic, with no UI.
  - The model and its status rules.
  - `config.json` and `app-state.json`, read and written atomically with permissions `0600`.
  - The only code that runs `gh` (`GitHub.swift`, plus `SignIn.swift` for `gh auth login --web`).
  - Polling (`Poller.swift`) and notification decisions (`Engine.swift`).
- `Sources/GhDeployWatcher`: the SwiftUI/AppKit app.
  - The menu bar extra, the panel and Settings.
  - `WatcherStore`, the single source of truth for the UI.
  - The notifier and the PRD confirmation.
- `Sources/WatcherChecks`: an executable that runs every check suite.
  - It fakes `gh` with a `FakeRunner`, or with a temporary shell script named `gh`, and never calls
    GitHub.
  - The one exception is `GHDW_LIVE=1`, which makes a single read-only call against the first
    configured workflow.
- `Resources/`: `Info.plist` and `AppIcon.svg`, the source of the `.icns`.
- `scripts/`:
  - `build-app.sh`: build, sign, `--install`, `--check`;
  - `make-cert.sh`: the local signing identity; `GHDW_KEYCHAIN` picks another keychain;
  - `signing-key.swift`, `render-icon.swift`.

## Commands

Run from this folder (`app/`).

```sh
swift run WatcherChecks               # all checks, prints "checks ok (N suites)"
bash scripts/build-app.sh --check     # the same, through the build script
bash scripts/build-app.sh             # builds .build/bundle/GH Deploy Watcher.app
bash scripts/build-app.sh --install   # builds and installs to /Applications (quits the running app)
```

Bundle id `local.gh-deploy-watcher`, executable `GhDeployWatcher`, `LSUIElement` (menu bar only).

The plugin's selection window, in `ui-shell/`, is a separate app with its own bundle id. It builds to
`build/GhDeployWatcher.app` at the repo root and is never installed.

## Design docs

- [Native app design](../docs/superpowers/specs/2026-12-30-native-mac-app-design.md) and
  [plan](../docs/superpowers/plans/2026-12-30-native-mac-app.md)
- [In-app sign-in](../docs/superpowers/specs/2026-12-30-gh-sign-in-design.md)
- [Manual checks](../docs/manual-checks.md): what the checks cannot cover
