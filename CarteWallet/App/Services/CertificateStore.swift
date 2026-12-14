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

    // MARK: Certificati inclusi nell'app

    /// File presenti in App/Resources/Certificates al momento della build
    /// (preparati una volta sul Mac con tools/setup_certificates.py).
    private static func bundledFiles() -> [URL] {
        guard let dir = Bundle.main.url(forResource: "Certificates", withExtension: nil),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        else { return [] }
        return files.filter { !$0.lastPathComponent.hasPrefix(".") && $0.pathExtension.lowercased() != "md" }
    }

    private struct Bundled {
        var signer: X509Certificate?
        var keyPKCS1: Data?
        var p12: Data?
        var others: [X509Certificate] = []
        var isEmpty: Bool { signer == nil && keyPKCS1 == nil && p12 == nil }
    }

    private static func scanBundle() -> Bundled {
        var b = Bundled()
        for url in bundledFiles() {
            guard let data = try? Data(contentsOf: url) else { continue }
            let ext = url.pathExtension.lowercased()
            if ext == "p12" || ext == "pfx" { b.p12 = data; continue }
            // Un .pem può contenere sia il certificato sia la chiave: provo entrambi.
            if let cert = try? X509Certificate(der: data) {
                if cert.passTypeIdentifier != nil { b.signer = cert } else { b.others.append(cert) }
            }
            if let key = try? RSAPrivateKeyLoader.pkcs1DER(from: data) { b.keyPKCS1 = key }
        }
        return b
    }

    static var hasBundledCertificate: Bool { !scanBundle().isEmpty }

    private static var bundledP12Password: String {
        let v = (Bundle.main.object(forInfoDictionaryKey: "CWP12Password") as? String) ?? ""
        return v.hasPrefix("$(") ? "" : v
    }

    // MARK: Caricamento

    private static func publicKeyData(_ key: SecKey?) -> Data? {
        guard let key else { return nil }
        return SecKeyCopyExternalRepresentation(key, nil) as Data?
    }

    private static func fromP12(_ p12: Data, password: String) throws -> (X509Certificate, SecKey, [X509Certificate]) {
        let contents = try openP12(p12, password: password)
        var certRef: SecCertificate?
        var keyRef: SecKey?
        SecIdentityCopyCertificate(contents.identity, &certRef)
        SecIdentityCopyPrivateKey(contents.identity, &keyRef)
        guard let c = certRef else { throw SigningError.noCertificate }
        guard let k = keyRef else { throw SigningError.noPrivateKey }
        let chain = contents.chain.compactMap { try? X509Certificate(der: SecCertificateCopyData($0) as Data) }
        return (try X509Certificate(der: SecCertificateCopyData(c) as Data), k, chain)
    }

    private static func fromPEM(cert: X509Certificate?, keyPKCS1: Data?) throws -> (X509Certificate, SecKey) {
        guard let cert else { throw SigningError.noCertificate }
        guard let keyPKCS1 else { throw SigningError.noPrivateKey }
        let key = try makePrivateKey(keyPKCS1)
        // La chiave deve corrispondere al certificato.
        if let secCert = SecCertificateCreateWithData(nil, cert.der as CFData),
           let certPub = publicKeyData(SecCertificateCopyKey(secCert)),
           let keyPub = publicKeyData(SecKeyCopyPublicKey(key)),
           certPub != keyPub {
            throw SigningError.keyMismatch
        }
        return (cert, key)
    }

    /// Ordine: certificato incluso nell'app (build) → certificato importato nelle Impostazioni.
    static func loadMaterial(now: Date = Date()) throws -> SigningMaterial {
        let cert: X509Certificate
        let key: SecKey
        var candidates: [X509Certificate] = []

        let bundled = scanBundle()
        candidates += bundled.others
        if !bundled.isEmpty {
            if let p12 = bundled.p12 {
                let r = try fromP12(p12, password: bundledP12Password)
                cert = r.0; key = r.1; candidates += r.2
            } else {
                let r = try fromPEM(cert: bundled.signer, keyPKCS1: bundled.keyPKCS1)
                cert = r.0; key = r.1
            }
        } else if let p12 = read(.p12) {
            let password = read(.p12Password).map { String(decoding: $0, as: UTF8.self) } ?? ""
            let r = try fromP12(p12, password: password)
            cert = r.0; key = r.1; candidates += r.2
        } else {
            let stored = read(.certificate).flatMap { try? X509Certificate(der: $0) }
            let r = try fromPEM(cert: stored, keyPKCS1: read(.privateKey))
            cert = r.0; key = r.1
        }

        guard cert.isRSA else { throw SigningError.notRSA }
        if let na = cert.notAfter, now > na { throw SigningError.expired(na) }

        if let w = read(.wwdr), let x = try? X509Certificate(der: w) { candidates.append(x) }
        guard let wwdr = candidates.first(where: { $0.subjectDER != cert.subjectDER && cert.isIssued(by: $0) }) else {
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
            let source = hasBundledCertificate ? "incluso nell'app"
                : (read(.p12) != nil ? "file .p12 importato" : ".cer + chiave .pem importati")
            return Status(certificate: m.certificate, source: source, problem: nil)
        } catch {
            var cert = scanBundle().signer
            if cert == nil, let d = read(.certificate) { cert = try? X509Certificate(der: d) }
            return Status(certificate: cert, source: nil, problem: error.localizedDescription)
        }
    }
}
