#!/usr/bin/env python3
"""
make_pass.py — genera e firma un .pkpass (storeCard) da riga di comando, sul Mac.

Utile per provare subito certificati e carte prima di installare l'app, e come
riferimento della stessa logica usata dall'app (pass.json, manifest SHA-1,
firma PKCS#7 detached SHA-256 con certificato Pass Type ID + intermedio WWDR).

Requisiti: Python 3.8+ e `openssl` (nessun pacchetto pip).

Esempi
  # una carta
  python3 tools/make_pass.py --cert cert/pass.cer --key cert/passkey.pem \\
      --wwdr cert/AppleWWDRCAG4.cer --store "Negozio" --number 1234567 \\
      --format qr --value 0400000000001 --color "#1E7B34" --out negozio.pkpass

  # più carte da un file JSON (vedi tools/cards.example.json)
  python3 tools/make_pass.py --p12 cert/pass.p12 --p12-pass segreta \\
      --wwdr cert/AppleWWDRCAG4.cer --cards tools/cards.json --out-dir pass/

Il .pkpass si apre su iPhone via AirDrop/Mail/File, oppure su Mac con doppio clic.
Pass Type ID e Team ID sono letti dal certificato (UID e OU).
"""
import argparse
import hashlib
import json
import os
import re
import struct
import subprocess
import sys
import tempfile
import uuid
import zipfile
import zlib

WALLET_FORMAT = {
    "qr": "PKBarcodeFormatQR",
    "datamatrix": "PKBarcodeFormatQR",
    "pdf417": "PKBarcodeFormatPDF417",
    "aztec": "PKBarcodeFormatAztec",
}  # tutto il resto (ean13, ean8, upca, code39, itf, ...) -> Code128


def die(msg):
    sys.exit(f"errore: {msg}")


def openssl(*args, data=None):
    try:
        r = subprocess.run(["openssl", *args], input=data, capture_output=True)
    except FileNotFoundError:
        die("openssl non trovato nel PATH")
    if r.returncode != 0:
        raise RuntimeError(r.stderr.decode(errors="replace").strip())
    return r.stdout


def to_pem_cert(path, tmp):
    """Accetta .cer (DER) o .pem e restituisce il percorso di un PEM."""
    out = os.path.join(tmp, os.path.basename(path) + ".pem")
    with open(path, "rb") as f:
        raw = f.read()
    inform = "PEM" if b"-----BEGIN" in raw else "DER"
    openssl("x509", "-inform", inform, "-in", path, "-out", out)
    return out


def extract_p12(p12, password, tmp):
    cert, key = os.path.join(tmp, "p12cert.pem"), os.path.join(tmp, "p12key.pem")
    for extra in ([], ["-legacy"]):
        try:
            openssl("pkcs12", *extra, "-in", p12, "-passin", f"pass:{password}", "-clcerts", "-nokeys", "-out", cert)
            openssl("pkcs12", *extra, "-in", p12, "-passin", f"pass:{password}", "-nocerts", "-nodes", "-out", key)
            return cert, key
        except RuntimeError as e:
            last = e
    die(f"impossibile leggere il .p12 (password errata?): {last}")


def subject_field(cert_pem, field):
    subj = openssl("x509", "-in", cert_pem, "-noout", "-subject", "-nameopt", "RFC2253").decode()
    m = re.search(rf"(?:^|[,=\s]){field}=([^,\n]+)", subj.replace("subject=", ",", 1))
    return m.group(1).strip() if m else None


def check_cert(cert_pem, wwdr_pem):
    try:
        openssl("x509", "-in", cert_pem, "-noout", "-checkend", "0")
    except RuntimeError:
        die("il certificato Pass Type ID è scaduto")
    issuer = openssl("x509", "-in", cert_pem, "-noout", "-issuer_hash").strip()
    wwdr_subject = openssl("x509", "-in", wwdr_pem, "-noout", "-subject_hash").strip()
    if issuer != wwdr_subject:
        who = openssl("x509", "-in", cert_pem, "-noout", "-issuer").decode().strip()
        die(f"il certificato WWDR non è quello che ha emesso il tuo certificato ({who}). Scarica quello giusto da apple.com/certificateauthority")


# --- PNG minimale (senza Pillow): icona quadrata con cerchio centrale --------

def png(width, height, pixel):
    rows = b"".join(b"\x00" + b"".join(bytes(pixel(x, y)) for x in range(width)) for y in range(height))

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b""))


def hex_rgb(h):
    h = h.lstrip("#")
    if not re.fullmatch(r"[0-9a-fA-F]{6}", h):
        die(f"colore non valido: {h}")
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))


def images(bg, fg):
    out = {}
    for suffix, scale in (("", 1), ("@2x", 2), ("@3x", 3)):
        n = 29 * scale
        out[f"icon{suffix}.png"] = png(n, n, lambda x, y: (*bg, 255))
        m = 50 * scale
        r, c = m * 0.46, (m - 1) / 2

        def logo(x, y, r=r, c=c):
            return (*fg, 255) if (x - c) ** 2 + (y - c) ** 2 <= r * r else (0, 0, 0, 0)
        out[f"logo{suffix}.png"] = png(m, m, logo)
    return out


# --- pass ------------------------------------------------------------------

def rgb_css(c):
    return f"rgb({c[0]}, {c[1]}, {c[2]})"


def contrasting(bg):
    lum = (0.2126 * bg[0] + 0.7152 * bg[1] + 0.0722 * bg[2]) / 255
    return (0, 0, 0) if lum > 0.55 else (255, 255, 255)


def pass_json(card, pass_type, team):
    fmt = card.get("format", "qr").lower().replace("-", "")
    wallet = WALLET_FORMAT.get(fmt, "PKBarcodeFormatCode128")
    value = str(card["value"])
    number = str(card.get("number") or value)
    store = card.get("store") or "Carta fedeltà"
    bg = hex_rgb(card.get("color", "#1E7B34"))
    fg = hex_rgb(card["text_color"]) if card.get("text_color") else contrasting(bg)
    barcode = {"format": wallet, "message": value, "altText": number,
               "messageEncoding": "iso-8859-1" if wallet.endswith("Code128") else "utf-8"}
    store_card = {
        "primaryFields": [{"key": "number", "label": "NUMERO CARTA", "value": number}],
        "backFields": [{"key": "code", "label": f"Contenuto del codice ({fmt.upper()})", "value": value}],
    }
    if card.get("holder"):
        store_card["secondaryFields"] = [{"key": "holder", "label": "TITOLARE", "value": card["holder"]}]
    if wallet.endswith("Code128") and fmt not in ("code128", "128"):
        print(f"  nota: Wallet non supporta {fmt.upper()}, il codice sarà mostrato come Code 128", file=sys.stderr)
    return {
        "formatVersion": 1, "passTypeIdentifier": pass_type, "teamIdentifier": team,
        "serialNumber": card.get("serial") or str(uuid.uuid5(uuid.NAMESPACE_URL, f"{store}|{value}")),
        "organizationName": store, "description": f"Carta {store}", "logoText": store,
        "backgroundColor": rgb_css(bg), "foregroundColor": rgb_css(fg), "labelColor": rgb_css(fg),
        "barcodes": [barcode], "barcode": barcode, "storeCard": store_card, "sharingProhibited": True,
    }, bg, fg


def build(card, cert_pem, key_pem, wwdr_pem, pass_type, team, out_path, tmp):
    pj, bg, fg = pass_json(card, pass_type, team)
    files = {"pass.json": json.dumps(pj, indent=2, ensure_ascii=False).encode()}
    files.update(images(bg, fg))
    manifest = json.dumps({n: hashlib.sha1(d).hexdigest() for n, d in sorted(files.items())}, indent=2).encode()
    mpath = os.path.join(tmp, "manifest.json")
    with open(mpath, "wb") as f:
        f.write(manifest)
    signature = openssl("smime", "-sign", "-binary", "-md", "sha256", "-signer", cert_pem, "-inkey", key_pem,
                        "-certfile", wwdr_pem, "-in", mpath, "-outform", "DER")
    with zipfile.ZipFile(out_path, "w", zipfile.ZIP_DEFLATED) as z:
        for name, data in sorted(files.items()):
            z.writestr(name, data)
        z.writestr("manifest.json", manifest)
        z.writestr("signature", signature)
    print(f"✓ {out_path}  ({pj['organizationName']}, {pj['barcodes'][0]['format']})")


def main():
    ap = argparse.ArgumentParser(description="Genera e firma .pkpass per Apple Wallet (storeCard).")
    g = ap.add_argument_group("certificati")
    g.add_argument("--cert", help="certificato Pass Type ID (.cer DER o .pem)")
    g.add_argument("--key", help="chiave privata .pem (es. cert/passkey.pem)")
    g.add_argument("--p12", help="in alternativa: file .p12 con certificato e chiave")
    g.add_argument("--p12-pass", default="", help="password del .p12")
    g.add_argument("--wwdr", required=True, help="intermedio Apple WWDR (es. AppleWWDRCAG4.cer)")
    g.add_argument("--pass-type-id", help="sovrascrive il Pass Type ID letto dal certificato")
    g.add_argument("--team-id", help="sovrascrive il Team ID letto dal certificato")
    c = ap.add_argument_group("carta singola")
    c.add_argument("--store"); c.add_argument("--number"); c.add_argument("--holder")
    c.add_argument("--format", default="qr", help="qr, ean13, ean8, code128, code39, pdf417, aztec…")
    c.add_argument("--value", help="contenuto esatto del codice")
    c.add_argument("--color", default="#1E7B34"); c.add_argument("--text-color")
    c.add_argument("--out", default="carta.pkpass")
    b = ap.add_argument_group("più carte")
    b.add_argument("--cards", help="file JSON con una lista di carte (vedi cards.example.json)")
    b.add_argument("--out-dir", default=".")
    a = ap.parse_args()

    with tempfile.TemporaryDirectory() as tmp:
        if a.p12:
            cert_pem, key_pem = extract_p12(a.p12, a.p12_pass, tmp)
        elif a.cert and a.key:
            cert_pem, key_pem = to_pem_cert(a.cert, tmp), a.key
        else:
            die("servono --p12 oppure --cert e --key")
        wwdr_pem = to_pem_cert(a.wwdr, tmp)
        check_cert(cert_pem, wwdr_pem)
        pass_type = a.pass_type_id or subject_field(cert_pem, "UID") or die("Pass Type ID non trovato: usa --pass-type-id")
        team = a.team_id or subject_field(cert_pem, "OU") or die("Team ID non trovato: usa --team-id")
        print(f"Pass Type ID: {pass_type}   Team ID: {team}")

        if a.cards:
            with open(a.cards, encoding="utf-8") as f:
                cards = json.load(f)
            os.makedirs(a.out_dir, exist_ok=True)
            for card in cards:
                slug = re.sub(r"[^A-Za-z0-9]+", "-", card.get("store", "carta")).strip("-").lower() or "carta"
                build(card, cert_pem, key_pem, wwdr_pem, pass_type, team, os.path.join(a.out_dir, f"{slug}.pkpass"), tmp)
        else:
            if not a.value:
                die("manca --value (contenuto del codice)")
            card = {"store": a.store, "number": a.number, "holder": a.holder, "format": a.format,
                    "value": a.value, "color": a.color, "text_color": a.text_color}
            build(card, cert_pem, key_pem, wwdr_pem, pass_type, team, a.out, tmp)


if __name__ == "__main__":
    main()
