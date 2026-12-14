#!/usr/bin/env python3
"""
setup_certificates.py: prepara il certificato Pass Type ID da INCLUDERE NELL'APP.
Si lancia UNA VOLTA sul Mac, prima di compilare l'app con Xcode.

Cosa fa:
  1. cerca nella cartella indicata (default: CarteWallet/cert) il certificato
     scaricato da developer.apple.com (.cer) con la sua chiave (.pem/.key),
     oppure un .p12 esportato dal Portachiavi (chiede la password);
  2. controlla che chiave e certificato corrispondano e che non sia scaduto;
  3. scarica da apple.com il certificato intermedio Apple WWDR giusto
     (se non è già nella cartella);
  4. copia tutto in App/Resources/Certificates/ (file esclusi da git),
     così Xcode lo inserisce nell'app;
  5. scrive Config/Local.xcconfig con Pass Type ID e Team ID letti dal certificato.

Uso:
  python3 tools/setup_certificates.py                # usa ./cert
  python3 tools/setup_certificates.py ~/Desktop/cert

Richiede solo python3 e openssl (già presenti su macOS).
"""
import argparse
import getpass
import glob
import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEST = os.path.join(ROOT, "App", "Resources", "Certificates")
LOCAL_XCCONFIG = os.path.join(ROOT, "Config", "Local.xcconfig")
WWDR_URL = "https://www.apple.com/certificateauthority/AppleWWDRCA{gen}.cer"


def die(msg):
    sys.exit(f"\n✗ {msg}")


def ok(msg):
    print(f"✓ {msg}")


def openssl(*args, data=None, check=True):
    r = subprocess.run(["openssl", *args], input=data, capture_output=True)
    if check and r.returncode != 0:
        raise RuntimeError(r.stderr.decode(errors="replace").strip() or "openssl ha restituito un errore")
    return r


def read(path):
    with open(path, "rb") as f:
        return f.read()


def as_cert_pem(path, tmp):
    """Restituisce un PEM del certificato (accetta DER o PEM), oppure None se non è un certificato."""
    out = os.path.join(tmp, f"{len(os.listdir(tmp))}-{os.path.basename(path)}.crt.pem")
    raw = read(path)
    if b"-----BEGIN" in raw and b"CERTIFICATE-----" not in raw:
        return None
    inform = "PEM" if b"-----BEGIN" in raw else "DER"
    r = openssl("x509", "-inform", inform, "-in", path, "-out", out, check=False)
    return out if r.returncode == 0 else None


def field(cert_pem, which, name):
    """Legge un campo del subject/issuer (tollerante ai formati OpenSSL e LibreSSL)."""
    text = openssl("x509", "-in", cert_pem, "-noout", f"-{which}").stdout.decode()
    names = {"UID": r"(?:UID|userId|0\.9\.2342\.19200300\.100\.1\.1)", "OU": "OU", "CN": "CN"}[name]
    m = re.search(rf"(?:^|[,/=\s]){names}\s*=\s*([^,/\n]+)", text.split("=", 1)[1] if "=" in text else text)
    return m.group(1).strip() if m else None


def modulus_cert(cert_pem):
    return openssl("x509", "-in", cert_pem, "-noout", "-modulus").stdout.strip()


def find_inputs(folder, tmp, p12_password):
    certs, keys, p12s = [], [], []
    for path in sorted(glob.glob(os.path.join(folder, "*"))):
        ext = os.path.splitext(path)[1].lower()
        if ext in (".p12", ".pfx"):
            p12s.append(path)
            continue
        if ext not in (".cer", ".crt", ".der", ".pem", ".key"):
            continue
        raw = read(path)
        if b"PRIVATE KEY-----" in raw:
            keys.append(path)
        pem = as_cert_pem(path, tmp)
        if pem:
            certs.append(pem)

    if p12s and not keys:
        p12 = p12s[0]
        password = p12_password if p12_password is not None else getpass.getpass(f"Password di {os.path.basename(p12)}: ")
        cert_out, key_out = os.path.join(tmp, "p12-cert.pem"), os.path.join(tmp, "p12-key.pem")
        for extra in ([], ["-legacy"]):
            try:
                openssl("pkcs12", *extra, "-in", p12, "-passin", f"pass:{password}", "-clcerts", "-nokeys", "-out", cert_out)
                openssl("pkcs12", *extra, "-in", p12, "-passin", f"pass:{password}", "-nocerts", "-nodes", "-out", key_out)
                break
            except RuntimeError:
                continue
        else:
            die(f"Impossibile aprire {os.path.basename(p12)}: password errata?")
        certs.insert(0, cert_out)
        keys.insert(0, key_out)
        ok(f"letto {os.path.basename(p12)}")
    return certs, keys


def main():
    ap = argparse.ArgumentParser(description="Prepara il certificato Pass Type ID da includere nell'app.")
    ap.add_argument("folder", nargs="?", default=os.path.join(ROOT, "cert"),
                    help="cartella con .cer + chiave .pem, oppure .p12 (default: CarteWallet/cert)")
    ap.add_argument("--p12-password", help="password del .p12 (altrimenti viene chiesta)")
    ap.add_argument("--wwdr", help="file WWDR già scaricato (altrimenti viene scaricato da apple.com)")
    ap.add_argument("--bundle-prefix", help="prefisso bundle ID dell'app (default: ricavato dal Pass Type ID)")
    a = ap.parse_args()

    if shutil.which("openssl") is None:
        die("openssl non trovato")
    folder = os.path.abspath(os.path.expanduser(a.folder))
    if not os.path.isdir(folder):
        die(f"Cartella non trovata: {folder}\nCrea la cartella e mettici il .cer scaricato da Apple con la chiave .pem (o il .p12).")

    with tempfile.TemporaryDirectory() as tmp:
        certs, keys = find_inputs(folder, tmp, a.p12_password)

        signer = next((c for c in certs if (field(c, "subject", "UID") or "").startswith("pass.")), None)
        if not signer:
            die("Nessun certificato Pass Type ID trovato nella cartella.\n"
                "Scaricalo da developer.apple.com › Certificates, Identifiers & Profiles › Identifiers › Pass Type IDs.")
        pass_type = field(signer, "subject", "UID")
        team = field(signer, "subject", "OU")
        ok(f"certificato Pass Type ID: {pass_type} (Team {team})")

        if openssl("x509", "-in", signer, "-noout", "-checkend", "0", check=False).returncode != 0:
            die("Il certificato è scaduto: creane uno nuovo su developer.apple.com.")
        end = openssl("x509", "-in", signer, "-noout", "-enddate").stdout.decode().strip().split("=", 1)[1]
        ok(f"valido fino al {end}")

        mod = modulus_cert(signer)
        key = None
        for k in keys:
            r = openssl("rsa", "-in", k, "-noout", "-modulus", "-passin", "pass:", check=False)
            if r.returncode == 0 and r.stdout.strip() == mod:
                key = k
                break
        if not key:
            die("Nessuna chiave privata corrisponde al certificato.\n"
                "Serve la chiave usata per creare la CSR (es. passkey.pem), oppure esporta un .p12 dal Portachiavi.")
        ok(f"chiave privata corrispondente: {os.path.basename(key)}")

        # WWDR: nella cartella, da --wwdr, oppure scaricato da apple.com.
        issuer_hash = openssl("x509", "-in", signer, "-noout", "-issuer_hash").stdout.strip()
        candidates = [c for c in certs if c != signer]
        if a.wwdr:
            c = as_cert_pem(a.wwdr, tmp)
            candidates.insert(0, c) if c else die(f"{a.wwdr} non è un certificato")
        wwdr = next((c for c in candidates
                     if openssl("x509", "-in", c, "-noout", "-subject_hash").stdout.strip() == issuer_hash), None)
        gen = field(signer, "issuer", "OU") or "G4"
        if not wwdr:
            url = WWDR_URL.format(gen=gen)
            dl = os.path.join(tmp, f"AppleWWDRCA{gen}.cer")
            print(f"… scarico {url}")
            r = subprocess.run(["curl", "-fsSL", "-o", dl, url], capture_output=True)
            if r.returncode != 0:
                die(f"Download non riuscito. Scarica a mano {url} e mettilo nella cartella {folder}")
            wwdr = as_cert_pem(dl, tmp)
            if not wwdr or openssl("x509", "-in", wwdr, "-noout", "-subject_hash").stdout.strip() != issuer_hash:
                die(f"Il certificato scaricato non è l'emittente del tuo certificato. Controlla su apple.com/certificateauthority")
        ok(f"certificato intermedio Apple WWDR {gen}")

        # Copia nell'app.
        os.makedirs(DEST, exist_ok=True)
        for old in glob.glob(os.path.join(DEST, "*")):
            if os.path.basename(old) != "README.md":
                os.remove(old)
        openssl("x509", "-in", signer, "-outform", "DER", "-out", os.path.join(DEST, "pass.cer"))
        openssl("pkey", "-in", key, "-out", os.path.join(DEST, "pass.key.pem"), "-passin", "pass:")
        os.chmod(os.path.join(DEST, "pass.key.pem"), 0o600)
        openssl("x509", "-in", wwdr, "-outform", "DER", "-out", os.path.join(DEST, f"AppleWWDRCA{gen}.cer"))
        ok(f"file copiati in {os.path.relpath(DEST, ROOT)}/ (esclusi da git)")

    # Config/Local.xcconfig
    current = {}
    if os.path.exists(LOCAL_XCCONFIG):
        for line in open(LOCAL_XCCONFIG, encoding="utf-8"):
            m = re.match(r"\s*([A-Z_]+)\s*=\s*(.*?)\s*$", line)
            if m:
                current[m.group(1)] = m.group(2)
    if a.bundle_prefix:
        prefix = a.bundle_prefix
    elif current.get("BUNDLE_ID_PREFIX") and current["BUNDLE_ID_PREFIX"] != "com.example":
        prefix = current["BUNDLE_ID_PREFIX"]
    else:
        parts = pass_type.split(".")[1:-1]  # pass.com.nome.carte -> com.nome
        prefix = ".".join(parts) if len(parts) >= 2 else f"com.{team.lower()}"
    current.update({"BUNDLE_ID_PREFIX": prefix, "DEVELOPMENT_TEAM": team, "PASS_TYPE_ID": pass_type})
    with open(LOCAL_XCCONFIG, "w", encoding="utf-8") as f:
        f.write("// Generato da tools/setup_certificates.py (escluso da git)\n")
        for k, v in current.items():
            f.write(f"{k} = {v}\n")
    ok(f"Config/Local.xcconfig: BUNDLE_ID_PREFIX={prefix}, DEVELOPMENT_TEAM={team}, PASS_TYPE_ID={pass_type}")

    print("\nFatto. Ora apri CarteWallet.xcodeproj, collega l'iPhone e premi ▶︎ (Run).\n"
          "Il certificato è incluso nell'app: non devi importare nulla sul telefono.")


if __name__ == "__main__":
    main()
