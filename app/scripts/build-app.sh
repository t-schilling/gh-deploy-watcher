#!/bin/bash
# Build GH Deploy Watcher (release), assemble the .app bundle and sign it.
#
#   build-app.sh             build and sign app/.build/bundle/GH Deploy Watcher.app
#   build-app.sh --install   also install it to /Applications
#   build-app.sh --check     run the checks and stop
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
CERT="${GHDW_CERT_NAME:-GH Deploy Watcher Local}"
DEST="/Applications/GH Deploy Watcher.app"
BUILD="$ROOT/.build/bundle"
APP="$BUILD/GH Deploy Watcher.app"

INSTALL=0
case "${1:-}" in
  "") ;;
  --install) INSTALL=1 ;;
  --check) exec swift run WatcherChecks ;;
  *) echo "usage: build-app.sh [--install|--check]" >&2; exit 2 ;;
esac

echo "==> swift build"
swift build -c release --product GhDeployWatcher
BIN="$(swift build -c release --product GhDeployWatcher --show-bin-path)/GhDeployWatcher"

echo "==> assembling bundle"
rm -rf "$BUILD"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/GhDeployWatcher"
cp Resources/Info.plist "$APP/Contents/Info.plist"

ICONSET="$BUILD/AppIcon.iconset"
swift scripts/render-icon.swift Resources/AppIcon.svg "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

echo "==> signing"
# Capture first: piping into `grep -q` under pipefail can SIGPIPE-false-negative.
IDENTITIES="$(security find-identity -v -p codesigning || true)"
if grep -q "$CERT" <<<"$IDENTITIES"; then
  IDENTITY="$CERT"
  swiftc -O -suppress-warnings -o "$BUILD/signing-key" scripts/signing-key.swift
  if [ "$("$BUILD/signing-key" status "$HOME/Library/Keychains/login.keychain-db" "$CERT" || true)" = protected ]; then
    echo "macOS asks to let 'codesign' use the key '$CERT': choose Allow, never Always Allow."
  else
    echo "!!!! WARNING: any program can sign with '$CERT' without asking and take the app's" >&2
    echo "!!!! permissions. Run scripts/make-cert.sh once to protect the key." >&2
  fi
else
  IDENTITY="-"
  echo "!!!! WARNING: '$CERT' identity not found: signing AD-HOC." >&2
  echo "!!!! Notifications may not work. Run scripts/make-cert.sh once." >&2
fi
# Hardened runtime: blocks DYLD_INSERT_LIBRARIES and unsigned libraries, so no other code can
# run inside the app and borrow its permissions.
codesign --force --options runtime --sign "$IDENTITY" --identifier local.gh-deploy-watcher "$APP"
echo "Signing identity used: $IDENTITY"

if [ "$INSTALL" != 1 ]; then
  echo "Built $APP"
  exit 0
fi

echo "==> installing to $DEST"
if pgrep -x GhDeployWatcher >/dev/null; then
  echo "Quitting running GH Deploy Watcher..."
  pkill -x GhDeployWatcher || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x GhDeployWatcher >/dev/null || break; sleep 0.3; done
fi
TMPDEST="$DEST.new.$$"
rm -rf "$TMPDEST"
ditto "$APP" "$TMPDEST"
rm -rf "$DEST"
mv "$TMPDEST" "$DEST"
echo "Installed $DEST"
