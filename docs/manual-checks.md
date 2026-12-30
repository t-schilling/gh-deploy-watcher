# Manual checks for the native app

What `WatcherChecks` cannot cover. Verify these by hand after `build-app.sh --install`, before a release
or after changing the UI, notifications, signing or sign-in:

- [ ] Finder shows the cat icon for `/Applications/GH Deploy Watcher.app`.
- [ ] A new failure sends one notification, and **Open run** opens it.
- [ ] A PRD re-run asks for confirmation, and Cancel does nothing.
- [ ] A DEV re-run runs directly.
- [ ] After sleep and wake, one pass runs.
- [ ] Launch at login works after logging out and in.
- [ ] Sign in: with gh signed out, **Sign in to GitHub…** copies the code, opens github.com/login/device,
      and after approval the icon leaves gray and a pass runs. Cancel stops it.
- [ ] Switch account and Sign out in Settings > General.
- [ ] The menu bar outline follows the menu bar's appearance: check a dark menu bar while the system is in light mode.
- [ ] Hovering over the menu bar icon shows the status text.
- [ ] A bad token, or a broken `config.json` at launch, turns the icon gray, with the reason in the panel.
- [ ] Settings opens in front of other apps; a full click-through of both tabs works, including **Reset config…**.
