# Carte: carte fedeltà in Apple Wallet da uno screenshot

App iOS personale (SwiftUI, iOS 17+) che:

1. importa lo screenshot di una carta fedeltà (dalla libreria Foto o condiviso da un'altra app);
2. trova e decodifica QR code e codici a barre (Vision, on-device);
3. salva la carta in una libreria locale (SwiftData);
4. genera e **firma sul telefono** un pass Apple Wallet (`.pkpass`) con il tuo certificato Pass Type ID;
5. in alternativa mostra la carta a tutto schermo per la cassa, con luminosità al massimo.

Funziona **completamente offline**: niente server, niente account, nessuna dipendenza esterna.

```
CarteWallet/
├── CarteWallet.xcodeproj   progetto Xcode (generato da project.yml)
├── project.yml             definizione XcodeGen
├── Config/                 Base.xcconfig + Local.xcconfig (tuoi dati, ignorato da git)
├── App/                    app SwiftUI (Model, Services, Views, Resources)
├── ShareExtension/         estensione "Condividi" per ricevere screenshot
├── Shared/                 codice comune app + estensione (cartella App Group)
├── Core/                   pacchetto Swift WalletCore: DER, firma PKCS#7, ZIP,
│                           pass.json, encoder EAN/Code39/ITF, backup (+ test)
└── tools/make_pass.py      genera e firma .pkpass da riga di comando (Mac)
```

---

## 1. Setup Apple Developer (una tantum)

1. **Pass Type ID**: <https://developer.apple.com/account/resources/identifiers/list/passTypeId>
   → `+` → *Pass Type IDs* → es. `pass.com.tuonome.carte`.
2. **Certificato**: apri il Pass Type ID → *Create Certificate* → carica una CSR.
   - Se hai già una CSR con la sua chiave (es. `cert/CertificateSigningRequest.certSigningRequest`
     + `cert/passkey.pem`), usa quella.
   - Altrimenti: Accesso Portachiavi › Assistente Certificato › *Richiedi un certificato da
     un'autorità di certificazione* › salva su disco.
3. Scarica il certificato (`pass.cer`).
4. Scarica l'intermedio **Apple WWDR G4** (`AppleWWDRCAG4.cer`) da
   <https://www.apple.com/certificateauthority/>.
5. Se la chiave è nel Portachiavi del Mac: doppio clic su `pass.cer`, poi nel Portachiavi
   tasto destro sul certificato › *Esporta* › `.p12` con una password.

Ti serve alla fine **una** di queste combinazioni:

| Opzione | File |
|---|---|
| A | `pass.p12` (+ password) + `AppleWWDRCAG4.cer` |
| B | `pass.cer` + `passkey.pem` (chiave della CSR) + `AppleWWDRCAG4.cer` |

> ⚠️ La chiave privata (`.pem`/`.p12`) non va mai pubblicata né messa su git: il `.gitignore`
> della cartella esclude già questi file.

## 2. Prova subito i pass dal Mac (senza l'app)

```bash
cd CarteWallet
python3 tools/make_pass.py --cert cert/pass.cer --key cert/passkey.pem \
    --wwdr cert/AppleWWDRCAG4.cer \
    --store "Despar" --number "1234567" --holder "Nome" \
    --format qr --value "CONTENUTO_DEL_QR" --color "#1E7B34" --out despar.pkpass
```

Oppure copia `tools/cards.example.json` in `tools/cards.json` (ignorato da git), metti i dati
delle tue carte e usa `--cards tools/cards.json --out-dir pass/`. Invia i `.pkpass` all'iPhone
con AirDrop: se si aprono in Wallet, certificati e Pass Type ID sono a posto.

## 3. Compila e installa l'app sull'iPhone

Requisiti: Mac con Xcode 16 o successivo, iPhone con iOS 17+, account Apple Developer.

1. Crea la configurazione locale:
   ```bash
   cp Config/Local.xcconfig.example Config/Local.xcconfig
   ```
   e inserisci `BUNDLE_ID_PREFIX` (es. `com.tuonome`), `DEVELOPMENT_TEAM` (Team ID, da
   developer.apple.com › Membership) e `PASS_TYPE_ID`.
2. Apri `CarteWallet.xcodeproj`. Con la firma automatica Xcode registra da solo bundle ID,
   App Group (`group.<prefisso>.cartewallet`) e capability Wallet. Se in *Signing &
   Capabilities* compare un errore sull'App Group, premi *Try Again* o aggiungilo dal `+`
   con lo stesso nome (per entrambi i target, app ed estensione).
3. Collega l'iPhone, selezionalo come destinazione e premi ▶︎ (*Run*).
   Al primo avvio su iPhone: Impostazioni › Generali › VPN e gestione dispositivi ›
   autorizza il tuo profilo sviluppatore (e attiva la *Modalità sviluppatore* se richiesta).
4. Nell'app: ⚙︎ Impostazioni › **Importa file certificato…** e seleziona insieme i file
   dell'opzione A o B (dall'app File / iCloud Drive / AirDrop). Per il `.p12` viene chiesta la
   password. L'app riconosce da sola certificato, chiave e WWDR e mostra
   "Pronto per firmare i pass".

   *Alternativa per uso personale*: copia `AppleWWDRCAG4.cer`, `pass.cer` e `pass.key.pem` in
   `App/Resources/Certificates/` prima di compilare; al primo avvio vengono importati nel
   Portachiavi in automatico.

> Con un account sviluppatore a pagamento l'app installata da Xcode dura 1 anno; poi basta
> ricompilarla. Per installarla senza cavo puoi usare TestFlight (Product › Archive).

Se hai modificato `project.yml`, rigenera il progetto con `brew install xcodegen && xcodegen`.

## 4. Uso

- **Aggiungi carta**: `+` › *Da screenshot* (o, da un'altra app, *Condividi* › **Carte**:
  l'immagine viene importata alla prossima apertura dell'app). L'app trova il codice; se ce
  ne sono più di uno scegli quello giusto; se non ne trova puoi inserirlo a mano.
  Nome negozio, numero e colore vengono suggeriti dal testo (OCR): conferma sempre prima di salvare.
- **In cassa**: tocca la carta › *Mostra in cassa*: fondo bianco, codice grande, luminosità
  al massimo (ripristinata all'uscita).
- **Apple Wallet**: *Aggiungi ad Apple Wallet*. Se modifichi nome o colore, lo stesso pulsante
  aggiorna il pass già presente (stesso serial number).
- **Gestione**: modifica, elimina (swipe), riordina (Modifica), cerca.
- **Aggiorna da nuovo screenshot**: per i negozi che cambiano il codice.
- **Backup**: Impostazioni › Esporta libreria (JSON) / Importa backup.
- **Esporta .pkpass**: dal menu `…` della carta, per salvarlo o inviarlo.

### Formati dei codici

| Formato originale | In app (schermata cassa) | In Apple Wallet |
|---|---|---|
| QR, PDF417, Aztec, Code 128 | identico | identico |
| EAN-13, EAN-8, UPC-A, Code 39, ITF | identico | **Code 128** con lo stesso contenuto |
| UPC-E, Code 93, Codabar | Code 128 | Code 128 |
| Data Matrix | QR | QR |

Apple Wallet supporta solo QR, PDF417, Aztec e Code 128. Molti lettori in cassa leggono
qualunque formato e accettano il Code 128 con le stesse cifre; se un negozio non lo accetta,
usa la schermata cassa dell'app, che mostra il formato originale.

## 5. Problemi comuni

| Messaggio | Soluzione |
|---|---|
| "Manca il certificato intermedio Apple WWDR (… G4)" | importa `AppleWWDRCAG4.cer` (quello indicato nel messaggio) |
| "Formato .p12 non leggibile da iOS" | riesporta con `openssl pkcs12 -export -legacy -in pass.pem -inkey passkey.pem -out pass.p12` |
| "La chiave privata non corrisponde al certificato" | il `.cer` è stato creato con un'altra CSR: usa la chiave giusta o crea un nuovo certificato |
| "iOS ha rifiutato il pass" | Pass Type ID/Team ID diversi dal certificato, o certificato scaduto/revocato |
| Il pass si apre ma il codice non viene letto | controlla nel retro del pass il contenuto esatto; per EAN prova la schermata cassa |

## 6. Test

```bash
cd Core && swift test          # su Mac
# su Linux/Docker, con verifica openssl della firma:
docker run --rm -v "$PWD":/src -w /src swift:6.0-noble bash Tests/run-linux-tests.sh
```

I test coprono hash, DER, encoder dei codici a barre, euristiche OCR, backup e un test
end-to-end che genera un `.pkpass` firmato con una CA di prova e ne verifica la firma CMS
con `openssl cms -verify`.

## Privacy

Carte, screenshot, certificato e chiave restano sul dispositivo (SwiftData + Portachiavi,
`ThisDeviceOnly`). L'app non usa la rete. I backup JSON contengono i numeri delle carte:
conservali in un posto sicuro.
