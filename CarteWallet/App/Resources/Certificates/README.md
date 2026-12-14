# Certificato incluso nell'app

Questa cartella viene riempita da `tools/setup_certificates.py` (lanciato una volta sul Mac)
e Xcode la copia dentro l'app: così l'iPhone firma i pass senza importare nulla.

| File                | Contenuto                                        |
|---------------------|--------------------------------------------------|
| `pass.cer`          | certificato Pass Type ID (da developer.apple.com) |
| `pass.key.pem`      | chiave privata corrispondente                    |
| `AppleWWDRCAG4.cer` | intermedio Apple WWDR (pubblico)                 |

I certificati di questa cartella sono esclusi da git (vedi `.gitignore`):
**non pubblicare mai la chiave privata**, e non distribuire ad altri l'app compilata
con il tuo certificato dentro.
