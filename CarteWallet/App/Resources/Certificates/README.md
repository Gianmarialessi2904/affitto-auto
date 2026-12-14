# Certificati inclusi nell'app (facoltativo)

Per uso personale puoi includere qui i file del certificato: al primo avvio
l'app li importa nel Portachiavi, senza passare dalle Impostazioni.

| File                     | Contenuto                                                   |
|--------------------------|-------------------------------------------------------------|
| `AppleWWDRCAG4.cer`      | Intermedio Apple WWDR G4 (pubblico, da apple.com/certificateauthority) |
| `pass.cer`               | Certificato Pass Type ID scaricato da developer.apple.com   |
| `pass.key.pem`           | Chiave privata della CSR (es. `cert/passkey.pem`)           |

I file `*.cer`, `*.pem`, `*.p12` di questa cartella sono esclusi da git
(vedi `.gitignore`): **non pubblicare mai la chiave privata.**
In alternativa importa i file dall'app: Impostazioni › Importa file certificato.
