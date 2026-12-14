import Foundation

/// Vista in sola lettura di un certificato X.509 (DER), con i campi che servono
/// per firmare un pass e per mostrare messaggi utili all'utente.
public struct X509Certificate {
    public let der: Data
    public let serialNumberDER: [UInt8]   // INTEGER completo (TLV)
    public let issuerDER: [UInt8]         // Name completo (TLV)
    public let subjectDER: [UInt8]        // Name completo (TLV)
    public let notBefore: Date?
    public let notAfter: Date?
    public let subject: [String: String]  // OID -> valore
    public let issuer: [String: String]
    public let publicKeyAlgorithmOID: String?

    public static let oidCN = "2.5.4.3"
    public static let oidOU = "2.5.4.11"
    public static let oidO = "2.5.4.10"
    public static let oidUID = "0.9.2342.19200300.100.1.1"
    public static let oidRSA = "1.2.840.113549.1.1.1"

    public init(der data: Data) throws {
        // Accetta anche un .pem: prende il primo blocco CERTIFICATE.
        let derData = PEM.blocks(from: data).first(where: { $0.label == "CERTIFICATE" || $0.label == "DER" })?.der ?? data
        let bytes = [UInt8](derData)
        let cert = try DER.parse(bytes)
        guard cert.tag == DER.sequence else { throw CertificateError.notACertificate }
        let tbs = try cert.child(0)
        var fields = try tbs.children()
        if let first = fields.first, first.tag == DER.contextSpecific(0) { fields.removeFirst() } // version
        guard fields.count >= 6 else { throw CertificateError.notACertificate }
        self.der = derData
        self.serialNumberDER = Array(fields[0].raw)
        self.issuerDER = Array(fields[2].raw)
        let validity = try fields[3].children()
        self.notBefore = validity.first?.dateValue
        self.notAfter = validity.count > 1 ? validity[1].dateValue : nil
        self.subjectDER = Array(fields[4].raw)
        self.issuer = try Self.parseName(fields[2])
        self.subject = try Self.parseName(fields[4])
        self.publicKeyAlgorithmOID = try? fields[5].child(0).child(0).oidString
    }

    private static func parseName(_ node: DER.Node) throws -> [String: String] {
        var out: [String: String] = [:]
        for rdn in try node.children() {
            for atv in try rdn.children() {
                let parts = try atv.children()
                if parts.count == 2, let oid = parts[0].oidString, let v = parts[1].stringValue {
                    out[oid] = v
                }
            }
        }
        return out
    }

    public var commonName: String? { subject[Self.oidCN] }
    /// Per i certificati Pass Type ID Apple: UID = pass type identifier.
    public var passTypeIdentifier: String? { subject[Self.oidUID] }
    /// Per i certificati Pass Type ID Apple: OU = Team ID.
    public var teamIdentifier: String? { subject[Self.oidOU] }
    public var isRSA: Bool { publicKeyAlgorithmOID == Self.oidRSA }

    public func isExpired(at date: Date = Date()) -> Bool {
        if let na = notAfter, date > na { return true }
        if let nb = notBefore, date < nb { return true }
        return false
    }

    /// true se `other` ha emesso questo certificato (confronto DN byte a byte).
    public func isIssued(by other: X509Certificate) -> Bool {
        issuerDER == other.subjectDER
    }
}

public enum CertificateError: Error, LocalizedError {
    case notACertificate
    case notAPrivateKey
    case unsupportedKey(String)

    public var errorDescription: String? {
        switch self {
        case .notACertificate: return "Il file non contiene un certificato X.509 valido."
        case .notAPrivateKey: return "Il file non contiene una chiave privata valida."
        case .unsupportedKey(let s): return "Chiave non supportata: \(s)."
        }
    }
}

/// Chiave privata RSA letta da PEM/DER (PKCS#1 o PKCS#8 non cifrato).
public enum RSAPrivateKeyLoader {
    /// Restituisce la chiave in formato PKCS#1 DER (quello accettato da SecKeyCreateWithData).
    public static func pkcs1DER(from data: Data) throws -> Data {
        let blocks = PEM.blocks(from: data)
        guard let block = blocks.first(where: { $0.label.contains("PRIVATE KEY") || $0.label == "DER" }) else {
            throw CertificateError.notAPrivateKey
        }
        if block.label.contains("ENCRYPTED") {
            throw CertificateError.unsupportedKey("chiave cifrata con password: esportala senza password o usa un .p12")
        }
        if block.label == "EC PRIVATE KEY" {
            throw CertificateError.unsupportedKey("chiave EC (Apple richiede RSA)")
        }
        let root = try DER.parse([UInt8](block.der))
        let items = try root.children()
        // PKCS#1: SEQUENCE { INTEGER 0, INTEGER n, INTEGER e, ... } (9 elementi)
        if items.count >= 9, items.allSatisfy({ $0.tag == DER.integer }) {
            return block.der
        }
        // PKCS#8: SEQUENCE { INTEGER 0, AlgorithmIdentifier, OCTET STRING { PKCS#1 } }
        if items.count >= 3, items[1].tag == DER.sequence, items[2].tag == DER.octetString {
            let alg = try items[1].child(0).oidString
            guard alg == X509Certificate.oidRSA else { throw CertificateError.unsupportedKey(alg ?? "?") }
            return Data(items[2].content)
        }
        throw CertificateError.notAPrivateKey
    }

    /// Lunghezza in bit del modulo RSA di una chiave PKCS#1.
    public static func modulusBits(pkcs1 der: Data) -> Int? {
        guard let root = try? DER.parse([UInt8](der)), let n = try? root.child(1) else { return nil }
        let bytes = n.content.drop(while: { $0 == 0 })
        return bytes.count * 8
    }
}
