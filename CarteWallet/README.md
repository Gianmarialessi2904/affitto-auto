# Carte: carte fedeltà in Apple Wallet da uno screenshot

App iOS personale (SwiftUI, iOS 17+) che:

1. importa lo screenshot di una carta fedeltà (dalla libreria Foto o condiviso da un'altra app);
2. trova e decodifica QR code e codici a barre (Vision, on-device);
3. salva la carta in una libreria locale (SwiftData);
4. genera e **firma sul telefono** un pass Apple Wallet (`.pkpass`) con il tuo certificato Pass Type ID;
5. in alternativa mostra la carta a tutto schermo per la cassa, con luminosità al massimo.

Il certificato di firma viene incluso nell'app in fase di build: sul telefono il flusso è
sempre lo stesso, *screenshot › firma › Wallet*.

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
└── tools/
    ├── setup_certificates.py   prepara il certificato da includere nell'app (una volta)
    └── make_pass.py            genera e firma .pkpass da riga di comando (Mac)
```

---

## Come funziona (uso quotidiano)

Apri l'app › **Scegli screenshot** (o **Fotocamera**) › l'app legge il codice, salva la
carta, **firma il pass** e mostra subito *Aggiungi ad Apple Wallet*. Sempre uguale, senza
domande. Funziona anche da un'altra app: *Condividi* › **Carte** (la carta viene creata alla
prossima apertura). Solo se nell'immagine non c'è un codice leggibile l'app ti chiede di
inserirlo a mano.

Il certificato è **già dentro l'app**: sul telefono non devi importare niente.

---

## 1. Il certificato: lo crei tu, una volta sola

Il certificato che firma i pass è personale: si crea con **il tuo** account Apple Developer
(nessun altro può farlo al posto tuo) e la sua chiave privata non va mai condivisa o messa su
GitHub.

1. Vai su <https://developer.apple.com/account/resources/identifiers/list/passTypeId>
   › `+` › **Pass Type IDs** › identificativo es. `pass.com.tuonome.carte` › *Register*.
2. Apri il Pass Type ID appena creato › **Create Certificate** › carica la CSR:
   - se hai già `CertificateSigningRequest.certSigningRequest` con la chiave `passkey.pem`, usa quella;
   - altrimenti sul Mac: *Accesso Portachiavi* › menu *Accesso Portachiavi* › *Assistente
     Certificato* › *Richiedi un certificato da un'autorità di certificazione…* › *Salvata su disco*.
3. Scarica il certificato (`pass.cer`).
4. Metti in una cartella `CarteWallet/cert/` (è esclusa da git):
   - `pass.cer` **+** `passkey.pem` (se la CSR l'hai fatta con la chiave in un file), **oppure**
   - un `.p12`: doppio clic su `pass.cer`, poi nel Portachiavi tasto destro sul certificato
     › *Esporta* › formato `.p12` con una password.

## 2. Includi il certificato nell'app (una volta, sul Mac)

```bash
cd CarteWallet
python3 tools/setup_certificates.py          # legge la cartella cert/
```

Lo script controlla che chiave e certificato corrispondano e che non sia scaduto, scarica da
apple.com l'intermedio Apple WWDR giusto, copia tutto in `App/Resources/Certificates/` e
scrive `Config/Local.xcconfig` (Pass Type ID, Team ID e prefisso dei bundle ID).
Nessun file del certificato finisce su git.

## 3. Installa l'app sull'iPhone

Requisiti: Mac con Xcode 16 o successivo, iPhone con iOS 17+, account Apple Developer.

1. Apri `CarteWallet.xcodeproj`, in *Settings › Accounts* di Xcode accedi con il tuo Apple ID
   sviluppatore.
2. Collega l'iPhone con il cavo, selezionalo in alto come destinazione e premi ▶︎ (*Run*).
   Con la firma automatica Xcode registra da solo bundle ID, App Group e capability Wallet.
   Se in *Signing & Capabilities* compare un errore sull'App Group, premi *Try Again*.
3. Sul telefono, la prima volta: *Impostazioni › Privacy e sicurezza › Modalità sviluppatore*
   (attivala e riavvia) e *Impostazioni › Generali › VPN e gestione dispositivi* › autorizza il
   tuo profilo.

Da qui in poi l'app resta sul telefono e funziona **senza Mac e senza internet**.

### Quanto resta installata

- L'app installata da Xcode con un account sviluppatore a pagamento funziona per **1 anno**
  (scadenza del profilo di sviluppo di Apple). Per rinnovarla: collega l'iPhone e premi di nuovo
  ▶︎. Carte e dati restano: è un aggiornamento, non una reinstallazione.
- Anche il certificato Pass Type ID scade (la data la mostra lo script e Impostazioni
  nell'app): quando succede, ne crei uno nuovo e rilanci `setup_certificates.py`.
- I pass già aggiunti ad Apple Wallet restano in Wallet anche se l'app scade.
- Alternativa senza cavo: *Product › Archive* e TestFlight (ogni build dura 90 giorni).

## 4. Altre funzioni

- **Personalizza la carta**: dalla carta › menu `…` › *Modifica e personalizza* (oppure il
  pulsante *Personalizza* appena creata). Puoi scegliere:
  - il **logo**: l'iniziale del negozio, un'**icona** da una galleria, oppure una **foto**
    (es. il logo del negozio salvato dal web; meglio PNG con sfondo trasparente), con
    l'opzione di prendere il colore di sfondo dal logo e di nascondere il nome accanto;
  - un'**immagine della carta** a tutta larghezza dietro al numero (foto orizzontale, circa 3:1);
  - i **colori** di sfondo e testo.

  Le scelte valgono sia nell'app sia in Apple Wallet: se il pass è già in Wallet viene
  aggiornato da solo quando salvi.

- **Mostra in cassa**: fondo bianco, codice grande, luminosità al massimo (ripristinata all'uscita).
- **Modifica** nome, colore, numero; se il pass è già in Wallet, *Aggiungi ad Apple Wallet* lo aggiorna.
- **Aggiorna da nuovo screenshot**: per i negozi che cambiano il codice.
- **Inserimento manuale** (menu `…` in home), riordino, ricerca, eliminazione.
- **Backup**: Impostazioni › Esporta libreria (JSON) / Importa backup.
- **Esporta .pkpass** dal menu `…` della carta.
- **Prova dei pass dal Mac** senza l'app:
  `python3 tools/make_pass.py --cert cert/pass.cer --key cert/passkey.pem --wwdr App/Resources/Certificates/AppleWWDRCAG4.cer --store "Negozio" --format qr --value "CONTENUTO" --out prova.pkpass`
  e invia il file all'iPhone con AirDrop.
- Il certificato si può anche importare dal telefono (Impostazioni › Importa file certificato),
  utile se non vuoi includerlo nell'app. Se è incluso, ha la precedenza.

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
| "Manca il certificato intermedio Apple WWDR (… G4)" | rilancia `setup_certificates.py` (scarica quello giusto) |
| "Nessuna chiave privata corrisponde al certificato" | il `.cer` è stato creato con un'altra CSR: usa la chiave giusta, esporta un `.p12` dal Portachiavi o crea un nuovo certificato |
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

Carte e screenshot restano sul dispositivo (SwiftData). Il certificato con la sua chiave è
dentro l'app che compili tu: è pensata per il tuo telefono, non condividere con altri il
file dell'app né la cartella `cert/`. L'app non usa la rete. I backup JSON contengono i numeri delle carte:
conservali in un posto sicuro.
