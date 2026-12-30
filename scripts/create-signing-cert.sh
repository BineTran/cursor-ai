#!/usr/bin/env bash
# Creates the self-signed "CursorAI Local" certificate in the login keychain. Run once per Mac.
set -euo pipefail

NAME="CursorAI Local"
if security find-identity -p codesigning | grep -q "\"$NAME\""; then
  echo "✅ \"$NAME\" already exists"
  exit 0
fi

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
umask 077
PASS="$(/usr/bin/openssl rand -hex 16)"

cat > "$WORK_DIR/cert.cnf" << EOF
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

/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$WORK_DIR/cert.cnf" \
  -keyout "$WORK_DIR/key.pem" -out "$WORK_DIR/cert.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -name "$NAME" -inkey "$WORK_DIR/key.pem" -in "$WORK_DIR/cert.pem" \
  -out "$WORK_DIR/cert.p12" -passout "pass:$PASS"
# Only codesign may use the key without asking
security import "$WORK_DIR/cert.p12" -k "$(security login-keychain | tr -d ' "')" -P "$PASS" -T /usr/bin/codesign
echo "✅ Created \"$NAME\""
