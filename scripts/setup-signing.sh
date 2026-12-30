#!/bin/bash
# Optional: creates a self-signed code-signing identity. Safe to run repeatedly.
# bundle.sh signs ad-hoc unless you opt in: EXPLORER_SIGN_IDENTITY="Explorer Local Dev" make app
# A stable identity keeps macOS privacy grants across rebuilds.
set -euo pipefail

IDENTITY="Explorer Local Dev"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

valid() { security find-identity -v -p codesigning | grep -F "\"$IDENTITY\""; }

if valid; then exit 0; fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# An earlier run may have imported the identity but failed to trust it.
if ! security find-certificate -c "$IDENTITY" -p "$KEYCHAIN" > "$TMP/cert.pem" 2>/dev/null; then
	cat > "$TMP/cert.conf" <<CONF
[req]
distinguished_name = name
x509_extensions = ext
prompt = no
[name]
CN = $IDENTITY
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CONF
	# The system LibreSSL: `security import` rejects OpenSSL 3's default PKCS#12 encryption.
	/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$TMP/cert.conf" \
		-keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
	# `security import` rejects an empty PKCS#12 password; this one only protects the temp file.
	PASS=$(/usr/bin/openssl rand -hex 16)
	/usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
		-name "$IDENTITY" -out "$TMP/identity.p12" -passout "pass:$PASS"
	security import "$TMP/identity.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign
fi

# macOS asks the user to approve this.
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$TMP/cert.pem"

valid
