#!/bin/bash
# One-time: create a self-signed code-signing identity "GH Deploy Watcher Local" so the
# app keeps a stable signature (and its notification permission) across rebuilds.
#
# The private key trusts no application: every signature asks you first, so no
# other program can sign itself as GH Deploy Watcher and inherit its permissions. Run it again
# on an identity made by an older version to protect that key (same certificate,
# so macOS keeps GH Deploy Watcher's permissions).
set -euo pipefail

NAME="${GHDW_CERT_NAME:-GH Deploy Watcher Local}"   # overridable for testing
KEYCHAIN="${GHDW_KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# Compiled, not run with `swift`: "Always Allow" on a keychain prompt would then trust only this
# throwaway binary, never the Swift interpreter that every script shares.
HELPER="$TMP/signing-key"
swiftc -O -o "$HELPER" "$ROOT/scripts/signing-key.swift" 2>/dev/null

trust() {
  echo "Trusting the certificate for code signing (asks for your password)..."
  security find-certificate -c "$NAME" -p "$KEYCHAIN" > "$TMP/cert.pem"
  security add-trusted-cert -p codeSign -k "$KEYCHAIN" "$TMP/cert.pem"
}

# Capture first: piping into `grep -q` under pipefail can SIGPIPE-false-negative.
IDENTITIES="$(security find-identity -v -p codesigning || true)"
if grep -q "$NAME" <<<"$IDENTITIES" || security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
  STATUS="$("$HELPER" status "$KEYCHAIN" "$NAME" || true)"
  case "$STATUS" in
    protected) echo "Identity '$NAME' already present and protected." ;;
    open)
      echo "Protecting the key of '$NAME'."
      echo "macOS asks to let 'signing-key' export the key: choose Allow (once)."
      "$HELPER" protect "$KEYCHAIN" "$NAME"
      ;;
    *) echo "Certificate '$NAME' has no private key in $KEYCHAIN: delete it in Keychain Access and run again." >&2
       exit 1 ;;
  esac
  IDENTITIES="$(security find-identity -v -p codesigning || true)"
  grep -q "$NAME" <<<"$IDENTITIES" || trust
  security find-identity -v -p codesigning | grep "$NAME" || true
  exit 0
fi

cat > "$TMP/openssl.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF

PASS="$(uuidgen)"
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -config "$TMP/openssl.cnf"
/usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" \
  -out "$TMP/ghdw.p12" -passout "pass:$PASS"

"$HELPER" import "$TMP/ghdw.p12" "$PASS" "$KEYCHAIN" "$NAME"
trust

echo "Done:"
security find-identity -v -p codesigning | grep "$NAME"
