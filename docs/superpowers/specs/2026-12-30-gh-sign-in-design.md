# In-app GitHub sign-in through gh (short design)

Issue #59. Follow-up to the native app (#58).

**Why.** When `gh` is not signed in, or its token is rejected, the icon turns gray. Today the only fix is to
open a terminal and run `gh auth login`. The owner wants to fix it from the app.

**Goals.**
- A **Sign in to GitHub…** button in the panel and in Settings > General when gh has no session.
- **Switch account…** and **Sign out…** in Settings > General.
- Polling resumes after sign-in without a relaunch.

**Non-goals.** Any token handling of the app's own. GitHub access stays in `gh`, which keeps the
token in the keychain.

**Approaches.**
1. Run `gh auth login --web` from the app (chosen).
2. Open Terminal with `gh auth login`. Simpler, but the owner still leaves the app.
3. Run GitHub's device flow in the app with its own OAuth app and token. Ruled out: it goes against the
   gh-only decision and is far more work and risk.

**Spike (2026-12-30, throwaway `GH_CONFIG_DIR`).** Run without a TTY, `gh auth login --web --hostname
github.com`:
- asks nothing, not even for Enter, and needs no `--git-protocol`, which is left out so the user's git
  setting stays as it is;
- prints `! First copy your one-time code: XXXX-XXXX` and the URL, and does not open a browser;
- waits until the code is approved; stopping the process leaves nothing behind.

**Design.**
- Core (`SignIn.swift`):
  - `signInArgs`, `signOutArgs(user:)`, `parseDeviceCode`;
  - `ProcessGhRunner.start(_:timeout:onOutput:completion:) -> LongRun`, which streams the output and
    ends as `success` / `failure(GhError)` / `cancelled` / `timedOut`, with a timeout of 15 min (the
    device code's lifetime).
- Store: `SignInState` is `idle` / `starting` / `waiting(code)` / `failed(message)`.
  - On the code, the app copies it to the clipboard and opens `https://github.com/login/device`.
  - On success, it re-checks gh and polls if polling is on.
  - A pass whose global error classifies as `.auth` re-checks gh, so a rejected token offers sign-in.
- Sign out runs `gh auth logout --hostname github.com --user <login>` after a confirmation dialog.
- If gh is missing, the panel shows `brew install gh` instead of the button.

**Left to the builder.** Layout and copy of the controls.
