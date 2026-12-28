#!/bin/bash
# Run once: makes the certificate make.sh signs with. Its only name is "Deskhand". It stays on this Mac, outside this folder.
# Keep "~/Library/Application Support/Deskhand Signing": with a new certificate macOS asks for the Accessibility permission once more.
set -euo pipefail
K="$HOME/Library/Application Support/Deskhand Signing"; [ -e "$K" ] && { echo "already there: $K"; exit 1; }
umask 077; W=$(mktemp -d); trap 'rm -rf "$W"' EXIT; mkdir -p "$K"
openssl rand -hex 24 > "$K/key"; export PW; PW=$(cat "$K/key")
cat > "$W/c.cnf" <<C
[req]
distinguished_name=n
x509_extensions=x
prompt=no
[n]
CN=Deskhand
[x]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
C
openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 7300 -config "$W/c.cnf" -keyout "$W/k.pem" -out "$W/c.pem" 2>/dev/null
openssl pkcs12 -export -inkey "$W/k.pem" -in "$W/c.pem" -name Deskhand -out "$W/c.p12" -passout env:PW
security create-keychain -p "$PW" "$K/deskhand.keychain-db"
security set-keychain-settings "$K/deskhand.keychain-db"
security import "$W/c.p12" -k "$K/deskhand.keychain-db" -P "$PW" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$PW" "$K/deskhand.keychain-db" >/dev/null
openssl x509 -in "$W/c.pem" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g' > "$K/id"
openssl x509 -in "$W/c.pem" -noout -subject -issuer -enddate
