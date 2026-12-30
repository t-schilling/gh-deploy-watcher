# GH Deploy Watcher (native macOS app)

Menu bar app that replaces the SwiftBar plugin. Work in progress.

## Prerequisites

- macOS 14 or later.
- Apple's Command Line Tools (`xcode-select --install`). Xcode is not needed.
- The [GitHub CLI](https://cli.github.com) `gh`, logged in with `gh auth login`.

## Build

Run from this folder (`app/`).

```sh
bash scripts/make-cert.sh             # once: creates the "GH Deploy Watcher Local" signing identity
bash scripts/build-app.sh             # builds .build/bundle/GH Deploy Watcher.app
bash scripts/build-app.sh --install   # builds and installs to /Applications
bash scripts/build-app.sh --check     # runs the checks only
```

`make-cert.sh` changes your login keychain and asks for your password. Without it the app is signed
ad-hoc, and notifications may not work.
