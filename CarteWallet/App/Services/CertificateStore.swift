import Foundation
import Security
import WalletCore

/// Materiale per firmare un pass: certificato Pass Type ID, chiave privata, intermedio WWDR.
struct SigningMaterial {
    let certificate: X509Certificate
    let privateKey: SecKey
    let wwdr: X509Certificate
}

enum SigningError: Error, LocalizedError {
    case noCertificate
    case noPrivateKey
    case noWWDR(issuer: String)
    case expired(Date)
    case keyMismatch
    case notRSA
    case notPassTypeCertificate
    case wrongPassword
    case p12Format
    case keychain(OSStatus)
    case signFailed(String)

    var errorDescription: String? {
        switch self {
        case .noCertificate:
            return "Nessun certificato Pass Type ID configurato. Vai in Impostazioni › Certificato e importa il file .p12 (oppure .cer + chiave .pem)."
        case .noPrivateKey:
            return "Manca la chiave privata del certificato. Importa il file .p12, oppure la chiave .pem generata insieme alla CSR."
        case .noWWDR(let issuer):
            return "Manca il certificato intermedio Apple WWDR (\(issuer)). Scaricalo da apple.com/certificateauthority e importalo in Impostazioni."
        case .expired(let d):
            return "Il certificato Pass Type ID è scaduto il \(d.formatted(date: .long, time: .omitted)). Creane uno nuovo su developer.apple.com e reimportalo."
        case .keyMismatch:
            return "La chiave privata non corrisponde al certificato importato."
        case .notRSA:
            return "Il certificato non usa una chiave RSA: Apple Wallet richiede certificati Pass Type ID RSA."
        case .notPassTypeCertificate:
            return "Questo non sembra un certificato Pass Type ID (manca il campo UID \"pass.…\")."
        case .wrongPassword:
            return "Password del file .p12 errata."
        case .p12Format:
            return "Formato .p12 non leggibile da iOS. Riesportalo con: openssl pkcs12 -export -legacy -in cert.pem -inkey key.pem -out pass.p12"
        case .keychain(let s):
            return "Errore del Portachiavi (\(s)): \(SecCopyErrorMessageString(s, nil) as String? ?? "sconosciuto")."
        case .signFailed(let m):
            return "Firma del pass non riuscita: \(m)"
        }
    }
}

/// Archivio di certificato, chiave e password nel Portachiavi del dispositivo
/// (accessibile solo su questo iPhone, dopo il primo sblocco).
enum CertificateStore {
    private enum Item: String, CaseIterable {
        case p12, p12Password, certificate, privateKey, wwdr
    }

    private static let service = "CarteWallet.signing"

    // MARK: Keychain

    private static func baseQuery(_ item: Item) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: item.rawValue]
    }

    private static func write(_ data: Data, _ item: Item) throws {
        SecItemDelete(baseQuery(item) as CFDictionary)
        var q = baseQuery(item)
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess else { throw SigningError.keychain(status) }
    }

    private static func read(_ item: Item) -> Data? {
        var q = baseQuery(item)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }

    private static func delete(_ item: Item) {
        SecItemDelete(baseQuery(item) as CFDictionary)
    }

    static func removeAll() {
        Item.allCases.forEach(delete)
    }

    // MARK: Import

    enum ImportedKind { case p12, signerCertificate, wwdr, privateKey }

    private struct P12Contents {
        let identity: SecIdentity
        let chain: [SecCertificate]
    }

    private static func openP12(_ data: Data, password: String) throws -> P12Contents {
        var items: CFArray?
        let options = [kSecImportExportPassphrase as String: password] as CFDictionary
        let status = SecPKCS12Import(data as CFData, options, &items)
        switch status {
        case errSecSuccess: break
        case errSecAuthFailed: throw SigningError.wrongPassword
        case errSecDecode, errSecUnknownFormat: throw SigningError.p12Format
        default: throw SigningError.keychain(status)
        }
        guard let list = items as? [[String: Any]], let first = list.first,
              let identityRef = first[kSecImportItemIdentity as String],
              CFGetTypeID(identityRef as CFTypeRef) == SecIdentityGetTypeID()
        else { throw SigningError.noPrivateKey }
        let identity = identityRef as! SecIdentity
        let chain = (first[kSecImportItemCertChain as String] as? [SecCertificate]) ?? []
        return P12Contents(identity: identity, chain: chain)
    }

    static func importP12(_ data: Data, password: String) throws {
        let contents = try openP12(data, password: password)
        var certRef: SecCertificate?
        SecIdentityCopyCertificate(contents.identity, &certRef)
        guard let cert = certRef else { throw SigningError.noCertificate }
        let x509 = try X509Certificate(der: SecCertificateCopyData(cert) as Data)
        guard x509.passTypeIdentifier != nil else { throw SigningError.notPassTypeCertificate }
        try write(data, .p12)
        try write(Data(password.utf8), .p12Password)
        delete(.certificate)
        delete(.privateKey)
    }

    /// Importa un .cer/.pem: riconosce da solo se è il certificato Pass Type ID o l'intermedio WWDR.
    @discardableResult
    static func importCertificateOrKey(_ data: Data) throws -> ImportedKind {
        if let cert = try? X509Certificate(der: data) {
            if cert.passTypeIdentifier != nil {
                guard cert.isRSA else { throw SigningError.notRSA }
                try write(cert.der, .certificate)
                delete(.p12); delete(.p12Password)
                return .signerCertificate
            }
            try write(cert.der, .wwdr)
            return .wwdr
        }
        let pkcs1 = try RSAPrivateKeyLoader.pkcs1DER(from: data)
        _ = try makePrivateKey(pkcs1) // valida
        try write(pkcs1, .privateKey)
        delete(.p12); delete(.p12Password)
        return .privateKey
    }

    private static func makePrivateKey(_ pkcs1: Data) throws -> SecKey {
        let attrs: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
                                    kSecAttrKeyClass as String: kSecAttrKeyClassPrivate]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(pkcs1 as CFData, attrs as CFDictionary, &error) else {
            throw SigningError.signFailed(error?.takeRetainedValue().localizedDescription ?? "chiave non valida")
        }
        return key
    }

    /// Al primo avvio importa eventuali file inclusi nell'app in fase di build
    /// (App/Resources/Certificates: pass.cer, pass.key.pem, AppleWWDRCA*.cer).
    static func bootstrapFromBundle() {
        guard read(.p12) == nil, read(.certificate) == nil else { return }
        for name in ["pass.cer", "pass.pem", "pass.key.pem", "passkey.pem"] {
            if let url = Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "Certificates")
                ?? Bundle.main.url(forResource: name, withExtension: nil),
               let data = try? Data(contentsOf: url) {
                _ = try? importCertificateOrKey(data)
            }
        }
    }

    private static func bundledWWDR() -> [X509Certificate] {
        let urls = ["cer", "pem"].flatMap { ext in
            (Bundle.main.urls(forResourcesWithExtension: ext, subdirectory: "Certificates") ?? [])
                + (Bundle.main.urls(forResourcesWithExtension: ext, subdirectory: nil) ?? [])
        }
        return urls.filter { $0.lastPathComponent.lowercased().contains("wwdr") }
            .compactMap { try? X509Certificate(der: Data(contentsOf: $0)) }
    }

    // MARK: Caricamento

    private static func publicKeyData(_ key: SecKey?) -> Data? {
        guard let key else { return nil }
        return SecKeyCopyExternalRepresentation(key, nil) as Data?
    }

    static func loadMaterial(now: Date = Date()) throws -> SigningMaterial {
        let cert: X509Certificate
        let key: SecKey
        var chain: [X509Certificate] = []

        if let p12 = read(.p12) {
            let password = read(.p12Password).map { String(decoding: $0, as: UTF8.self) } ?? ""
            let contents = try openP12(p12, password: password)
            var certRef: SecCertificate?
            var keyRef: SecKey?
            SecIdentityCopyCertificate(contents.identity, &certRef)
            SecIdentityCopyPrivateKey(contents.identity, &keyRef)
            guard let c = certRef else { throw SigningError.noCertificate }
            guard let k = keyRef else { throw SigningError.noPrivateKey }
            cert = try X509Certificate(der: SecCertificateCopyData(c) as Data)
            key = k
            chain = contents.chain.compactMap { try? X509Certificate(der: SecCertificateCopyData($0) as Data) }
        } else {
            guard let certData = read(.certificate) else { throw SigningError.noCertificate }
            guard let keyData = read(.privateKey) else { throw SigningError.noPrivateKey }
            cert = try X509Certificate(der: certData)
            key = try makePrivateKey(keyData)
            // La chiave deve corrispondere al certificato.
            if let secCert = SecCertificateCreateWithData(nil, certData as CFData),
               let certPub = publicKeyData(SecCertificateCopyKey(secCert)),
               let keyPub = publicKeyData(SecKeyCopyPublicKey(key)),
               certPub != keyPub {
                throw SigningError.keyMismatch
            }
        }

        guard cert.isRSA else { throw SigningError.notRSA }
        if let na = cert.notAfter, now > na { throw SigningError.expired(na) }

        var candidates: [X509Certificate] = []
        if let w = read(.wwdr), let x = try? X509Certificate(der: w) { candidates.append(x) }
        candidates += chain.filter { $0.subjectDER != cert.subjectDER }
        candidates += bundledWWDR()
        guard let wwdr = candidates.first(where: { cert.isIssued(by: $0) }) else {
            let issuer = [cert.issuer[X509Certificate.oidCN], cert.issuer[X509Certificate.oidOU]]
                .compactMap { $0 }.joined(separator: " – ")
            throw SigningError.noWWDR(issuer: issuer.isEmpty ? "emittente sconosciuto" : issuer)
        }
        return SigningMaterial(certificate: cert, privateKey: key, wwdr: wwdr)
    }

    // MARK: Stato (per le Impostazioni)

    struct Status {
        var certificate: X509Certificate?
        var source: String?
        var problem: String?
        var isReady: Bool { problem == nil && certificate != nil }
    }

    static func status() -> Status {
        do {
            let m = try loadMaterial()
            return Status(certificate: m.certificate, source: read(.p12) != nil ? "file .p12" : ".cer + chiave .pem",
                          problem: nil)
        } catch {
            var cert: X509Certificate?
            if let d = read(.certificate) { cert = try? X509Certificate(der: d) }
            return Status(certificate: cert, source: nil, problem: error.localizedDescription)
        }
    }
}
