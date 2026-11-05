#!/bin/bash
# One-time: creates a self-signed code signing identity "Medi Local Signing" in the
# login keychain. Builds signed with a stable identity keep their Accessibility
# permission across rebuilds; ad-hoc builds lose it every time.
#
# Undo: Keychain Access › login › My Certificates › delete "Medi Local Signing".
set -euo pipefail

NAME="Medi Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -p codesigning | grep -q "\"$NAME\""; then
    echo "\"$NAME\" already exists."
    exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/cert.conf" <<EOF
[ req ]
distinguished_name = dn
x509_extensions = ext
prompt = no
[ dn ]
CN = $NAME
[ ext ]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF

/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout "$WORK/key.pem" -out "$WORK/cert.pem" -config "$WORK/cert.conf" 2>/dev/null

PASS="medi-$RANDOM$RANDOM"
/usr/bin/openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
    -name "$NAME" -out "$WORK/identity.p12" -passout "pass:$PASS" 2>/dev/null

security import "$WORK/identity.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign >/dev/null

# A sandboxed shell can report success without writing anything; check for real.
if security find-identity -p codesigning | grep -q "\"$NAME\""; then
    echo "Created \"$NAME\" in the login keychain."
else
    echo "ERROR: \"$NAME\" is not in the keychain after import." >&2
    echo "Run this script from Terminal.app (not from a sandboxed shell)." >&2
    exit 1
fi
