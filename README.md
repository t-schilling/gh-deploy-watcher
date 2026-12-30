<p align="center"><img src="app/Resources/AppIcon.svg" width="96" alt="GH Deploy Watcher icon: a cat with a monocle"></p>

# GH Deploy Watcher

A macOS menu bar app that watches the GitHub Actions deploy workflows you choose. It shows each one's
latest run at a glance, notifies you when a deploy fails and can re-run the failed jobs.

- **Status at a glance.** A cat sits in the menu bar. Its face takes the color of the worst state.
- **One click to the run.** The panel lists each repo with its workflows: status, age and PR. Click a
  workflow to open its run on GitHub.
- **Failure notifications.** You are told once per failed run, with an **Open run** button.
- **Re-run failed jobs.** One button re-runs a failed workflow. A production (PRD) re-run asks first.
- **No tokens of its own.** All GitHub access goes through the [GitHub CLI](https://cli.github.com)
  (`gh`), which already keeps your login in the keychain.

There is no prebuilt download yet: you build the app on your Mac from this repo, in about five minutes.

## Requirements

- macOS 14 (Sonoma) or later.
- Apple's Command Line Tools: `xcode-select --install`. Xcode itself is not needed.
- The GitHub CLI: `brew install gh` (with [Homebrew](https://brew.sh)). You can sign in from the
  app, so you do not need `gh auth login` first.
- Read access to the repos you want to watch. To re-run jobs you also need write access.

## Install

```sh
git clone https://github.com/t-schilling/gh-deploy-watcher.git
cd gh-deploy-watcher/app
bash scripts/make-cert.sh             # once per Mac: creates a local signing certificate
bash scripts/build-app.sh --install   # builds the app and copies it to /Applications
```

Then open **GH Deploy Watcher** from /Applications. It lives only in the menu bar, with no Dock icon.

About the certificate:
- `make-cert.sh` creates a self-signed certificate named "GH Deploy Watcher Local" in your login
  keychain. It asks for your password to trust it for code signing.
- macOS ties notification permission and launch-at-login to the app's signature. With a fixed
  certificate they survive rebuilds. Without one the app is signed ad-hoc, and notifications may not work.
- When a build asks whether `codesign` may use the key, choose **Allow**, not **Always Allow**.
- The certificate never leaves your Mac and signs only what you build.

Gatekeeper does not get in the way: the app is built on your machine, not downloaded.

## First run

1. **Sign in.** If `gh` has no session, the panel shows **Sign in to GitHub…**.
   - The app copies a one-time code and opens github.com/login/device. Paste the code there and approve.
   - The app picks up the new session on its own.
2. **Choose what to watch.** Open **Settings… > Repos > Add repo…**.
   - Pick a repo (the list can take a few seconds with many repos), then its deploy workflows.
   - For each workflow the app suggests:
     - an environment: **PRD** when the name or file mentions `prd`, `prod` or `production`, otherwise **DEV**;
     - a short label.
   - Check both before you save. The environment decides which re-runs ask for confirmation.
3. **Start.** Press **Start polling** and allow notifications when macOS asks.
   - Failures that already exist are recorded silently. You are only notified of new ones.
4. **Optional.** Turn on **Launch at login** in Settings > General.

## Using it

### The menu bar icon

| Cat's face | Meaning |
|---|---|
| red | the latest run of a PRD workflow failed |
| orange | a DEV workflow failed, and no PRD one |
| yellow | something is running |
| green | everything you watch is fine |
| gray | polling is stopped, it is outside active hours, or something needs attention (hover for the reason) |

### The panel

- **At the top:**
  - **View**: Both / PRD / DEV;
  - **Poll now**;
  - the time of the last poll.
- **Error lines:** any problem shows here, with what to do about it. Outside active hours a line
  says so and when checking resumes (for example `Resumes Monday at 09:00`).
- **Repo list:**
  - Click a repo's name to collapse it to a one-line summary. A failure inside a collapsed repo still
    colors the icon.
  - Each workflow row shows a status dot, its label, the status, the age of the run and its PR or commit.
  - Click a row to open the run. Failed rows have a **Re-run** button, which re-runs only the failed
    jobs. On a PRD workflow it asks first, and Return and Esc both cancel.
- **Footer:** **Start/Stop polling**, **Settings…** and **Quit**.

### Settings

- **Repos:**
  - add or remove repos and workflows;
  - change a workflow's environment and label;
  - **Reset config…** to start over.
- **General:**
  - **Check every**: 1, 2 or 5 minutes;
  - **Check during**: **Always**, **Business hours** (Monday to Friday, 09:00–19:00) or **Custom**
    (a start time, an end time and the days of the week);
  - an estimate of the GitHub calls per hour, and per day when the hours are limited;
  - **Launch at login**;
  - your GitHub account, with **Switch account…** and **Sign out…**;
  - **Open config file**.

### How often it asks GitHub

- Each pass makes one API call per watched workflow. 28 workflows every minute is about 1,680 calls an hour.
- GitHub allows 5,000 an hour per account, shared with everything else that uses your `gh` login.
- Settings shows the estimate and warns above 2,500. Watch fewer workflows or check less often if
  you get close.
- After sleep, one pass runs as soon as the Mac wakes, if it is within active hours.

### Active hours

- Outside the hours you choose in **Check during**, the app does not ask GitHub on its own and sends
  no notifications. When the hours begin, for example Monday at 09:00, one pass runs at once and
  announces the failures that happened meanwhile, once each.
- **Poll now**, **Start polling** and **Re-run** still work at any time.
- Times are your Mac's local time. A Custom end before the start runs past midnight into the next
  day; the same start and end means the whole day. Public holidays are not skipped.

## Update

```sh
cd gh-deploy-watcher
git pull
bash app/scripts/build-app.sh --install
```

The install quits the running app. Open it again from /Applications. Your settings are kept.

## Troubleshooting

- **The cat is gray.** Hover over it, or open the panel, to see why:
  - **Not signed in to GitHub**, or the token was rejected: use **Sign in to GitHub…**.
  - **gh CLI not found**: install it with `brew install gh`. The app looks in your PATH,
    `/opt/homebrew/bin` and `/usr/local/bin`.
  - **config.json cannot be read**: the file was edited by hand and is broken. Fix it, or use
    **Reset config…** in Settings > Repos.
  - **Polling is stopped**: press **Start polling**.
- **No notifications.**
  - Check System Settings > Notifications > GH Deploy Watcher.
  - If the app was built without the certificate, run `bash app/scripts/make-cert.sh` and install again.
- **Launch at login says it needs approval.** Allow it in System Settings > General > Login Items.
- **Rate limit errors.** Choose a longer interval in Settings > General, or watch fewer workflows.
- **Starting from scratch.** Quit the app and delete `~/.config/gh-deploy-watcher/app-state.json`.
  What you watch (`config.json`) is kept.

## Where things live

Everything is in `~/.config/gh-deploy-watcher/`. Set `GH_DEPLOY_WATCHER_HOME` to use another folder.
An app opened from Finder does not see variables set in your shell.

- `config.json`: what to watch. You can edit it by hand; the app notices changes.
  ```json
  {
    "repos": [
      {
        "repo": "acme/api",
        "workflows": [
          { "file": "deploy-prd-eu.yaml", "env": "prd", "label": "PRD · EU" },
          { "file": "deploy-dev-eu.yaml", "env": "dev", "label": "DEV · EU" }
        ]
      }
    ]
  }
  ```
- `app-state.json`: whether polling is on, the view, the interval, the active hours, the last results
  and the runs already notified.

## Security and privacy

- The app stores no tokens. It runs `gh` for every GitHub call, so it can see what your `gh` login can see.
- It talks only to GitHub, through `gh`. Nothing is sent anywhere else, and it keeps no analytics.
- Signing in runs `gh auth login --web`. It does not change your git settings.
- **Sign out…** runs `gh auth logout`, which also signs `gh` out in your terminal.
- Re-running a PRD workflow redeploys production, which is why it asks first.
- Its files stay on your Mac in `~/.config/gh-deploy-watcher/`. They are written with permissions
  `0600`, readable only by you.

## Uninstall

1. Turn off **Launch at login** in Settings > General, then **Quit**.
2. Delete `/Applications/GH Deploy Watcher.app`.
3. Optional: delete `~/.config/gh-deploy-watcher/`.
4. Optional: remove the certificate. In Keychain Access, search for "GH Deploy Watcher Local" and
   delete the certificate and its private key.

## Coming from the SwiftBar plugin

This repo started as a SwiftBar plugin in Python, which the app replaces. The plugin was removed. Its
last version is at commit
[`a4d1cf0`](https://github.com/t-schilling/gh-deploy-watcher/tree/a4d1cf0).

- **Turn the plugin off first.** Run `./install.sh --uninstall` in your old checkout before you pull,
  or delete `gh-deploy-watcher.1m.py` from SwiftBar's plugin folder.
- **Your config carries over.** The app reads the same `config.json`, so your repos and workflows are
  already there.
- **The plugin's own state can go:** `~/.config/gh-deploy-watcher/state.json`, `state.lock` and `ui.lock`. The app
  does not use them.

## Development

See [app/README.md](app/README.md) for the code layout, the checks and the build scripts.

## License

MIT, see [LICENSE](LICENSE).
