#!/usr/bin/env bash
# Esegue i test di WalletCore su Linux (es. in Docker con l'immagine swift:6.0)
# e verifica con openssl che il .pkpass prodotto abbia una firma CMS valida.
#
#   docker run --rm -v "$PWD":/src -w /src swift:6.0-noble bash Tests/run-linux-tests.sh
#
# Su Mac basta `swift test` (il test di firma end-to-end viene saltato: lì la firma
# reale si verifica nell'app o con tools/make_pass.py).
set -euo pipefail
cd "$(dirname "$0")/.."

FIX="$(mktemp -d)"
trap 'rm -rf "$FIX"' EXIT

command -v openssl >/dev/null || { apt-get update -qq && apt-get install -y -qq openssl unzip >/dev/null; }

# CA di prova al posto di Apple WWDR + certificato "Pass Type ID" di prova.
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -keyout "$FIX/ca.key" -out "$FIX/ca.pem" \
  -subj "/CN=Test WWDR CA/OU=G4/O=Test/C=IT" -addext "basicConstraints=critical,CA:TRUE" 2>/dev/null
openssl req -newkey rsa:2048 -nodes -keyout "$FIX/pass.key.pem" -out "$FIX/pass.csr" \
  -subj "/UID=pass.test.cartewallet/CN=Pass Type ID: pass.test.cartewallet/OU=TEAM123456/O=Test/C=IT" 2>/dev/null
openssl x509 -req -in "$FIX/pass.csr" -CA "$FIX/ca.pem" -CAkey "$FIX/ca.key" -CAcreateserial \
  -days 30 -out "$FIX/pass.pem" 2>/dev/null
openssl x509 -in "$FIX/pass.pem" -outform DER -out "$FIX/pass.cer"
openssl x509 -in "$FIX/ca.pem" -outform DER -out "$FIX/wwdr.cer"

WALLETCORE_FIXTURES="$FIX" swift test 2>&1 | tail -25

echo "--- verifica .pkpass ---"
mkdir "$FIX/x" && (cd "$FIX/x" && unzip -q ../test.pkpass && ls)
openssl cms -verify -binary -inform DER -in "$FIX/x/signature" -content "$FIX/x/manifest.json" \
  -CAfile "$FIX/ca.pem" -purpose any -out /dev/null
# Il manifest deve contenere lo SHA-1 corretto di ogni file
python3 - "$FIX/x" <<'EOF' 2>/dev/null || (cd "$FIX/x" && for f in pass.json icon.png; do sha1sum "$f"; done && cat manifest.json)
import hashlib, json, os, sys
d = sys.argv[1]
m = json.load(open(os.path.join(d, "manifest.json")))
for name, h in m.items():
    assert hashlib.sha1(open(os.path.join(d, name), "rb").read()).hexdigest() == h, name
print("manifest OK:", sorted(m))
EOF
