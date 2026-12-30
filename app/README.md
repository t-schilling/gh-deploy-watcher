# GH Deploy Watcher (native macOS app)

Menu bar app (beta) that replaces the SwiftBar plugin: it shows the latest run of the deploy workflows
you choose, notifies you when one fails and can re-run its failed jobs.

## Prerequisites

- macOS 14 or later.
- Apple's Command Line Tools (`xcode-select --install`). Xcode is not needed.
- The [GitHub CLI](https://cli.github.com) `gh` (`brew install gh`). If it is not signed in, the panel
  and Settings > General offer **Sign in to GitHub…**: the app runs `gh auth login --web`, copies the
  one-time code and opens GitHub to approve it. Settings > General can also switch account or sign out.

## Build

Run from this folder (`app/`).

```sh
bash scripts/make-cert.sh             # once: creates the "GH Deploy Watcher Local" signing identity
bash scripts/build-app.sh             # builds .build/bundle/GH Deploy Watcher.app
bash scripts/build-app.sh --install   # builds and installs to /Applications
bash scripts/build-app.sh --check     # runs the checks only
```

`make-cert.sh` changes your login keychain (it adds the identity and trusts it for code signing) and
asks for your password. Without it the app is signed ad-hoc, and notifications may not work. When a
build asks to let `codesign` use the key, choose Allow, never Always Allow.

## First run

1. Install with `--install` and open **GH Deploy Watcher** from /Applications. It lives in the menu
   bar only, with no Dock icon.
2. In **Settings…**, add repos and workflows (skip this if you already use the plugin: its
   `config.json` is picked up).
3. Press **Start polling** and allow notifications. Failures that already exist do not notify.
4. To start it with your Mac, turn on **Launch at login** in Settings > General.
5. Once the app works, turn off the SwiftBar plugin: choose **Stop polling** in its menu, or remove it
   with `./install.sh --uninstall` from the repo root (your config stays). With both running you get
   duplicate notifications, and together they can exceed the GitHub rate limit.

## Where things live

In `~/.config/gh-deploy-watcher/`, or in `$GH_DEPLOY_WATCHER_HOME` if set (an app opened from Finder
does not see variables from your shell):

- `config.json`: what to watch. Shared with the plugin, same format.
- `app-state.json`: polling on/off, filter, interval, cached results and notified runs. App only.

## Owner checklist

Not covered by the checks; verify by hand after installing:

- [ ] Finder shows the cat icon for `/Applications/GH Deploy Watcher.app`.
- [ ] A new failure sends one notification, and **Open run** opens it.
- [ ] A PRD re-run asks for confirmation, and Cancel does nothing.
- [ ] A DEV re-run runs directly.
- [ ] After sleep and wake, one pass runs.
- [ ] Launch at login works after logging out and in.
- [ ] Sign in: with gh signed out, **Sign in to GitHub…** copies the code, opens github.com/login/device,
      and after approval the icon leaves gray and a pass runs. Cancel stops it.
- [ ] Switch account and Sign out in Settings > General.
