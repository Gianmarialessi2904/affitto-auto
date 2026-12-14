import Foundation

/// Costruisce una firma PKCS#7 / CMS SignedData "detached" (contenuto non incluso),
/// in formato DER, come richiesto dal file `signature` di un .pkpass.
///
/// Struttura prodotta (RFC 5652):
/// ContentInfo { signedData, SignedData {
///   version 1, digestAlgorithms {sha256}, encapContentInfo {data} (senza contenuto),
///   certificates [0] { firmatario, WWDR },
///   signerInfos { SignerInfo { version 1, issuerAndSerialNumber, sha256,
///                 signedAttrs [0] { contentType, signingTime, messageDigest },
///                 rsaEncryption, signature } } } }
///
/// La firma RSA vera e propria è delegata a `sign` (Security framework su iOS,
/// openssl nei test), così questo codice resta puro e verificabile.
public struct CMSSigner {
    public typealias RSASHA256Signer = (_ message: Data) throws -> Data

    static let oidData = "1.2.840.113549.1.7.1"
    static let oidSignedData = "1.2.840.113549.1.7.2"
    static let oidContentType = "1.2.840.113549.1.9.3"
    static let oidMessageDigest = "1.2.840.113549.1.9.4"
    static let oidSigningTime = "1.2.840.113549.1.9.5"
    static let oidSHA256 = "2.16.840.1.101.3.4.2.1"
    static let oidRSAEncryption = "1.2.840.113549.1.1.1"

    public let signerCertificate: X509Certificate
    public let chain: [X509Certificate]
    public let sign: RSASHA256Signer

    public init(signerCertificate: X509Certificate, chain: [X509Certificate], sign: @escaping RSASHA256Signer) {
        self.signerCertificate = signerCertificate
        self.chain = chain
        self.sign = sign
    }

    /// Attributi firmati codificati come SET (è questo che viene firmato con RSA).
    static func signedAttributes(contentDigest: [UInt8], signingTime: Date) -> [[UInt8]] {
        [
            DER.sequence([DER.oid(oidContentType), DER.set([DER.oid(oidData)])]),
            DER.sequence([DER.oid(oidSigningTime), DER.set([DER.utcTime(signingTime)])]),
            DER.sequence([DER.oid(oidMessageDigest), DER.set([DER.octetString(contentDigest)])]),
        ]
    }

    public func signDetached(_ content: Data, signingTime: Date = Date()) throws -> Data {
        let sha256Alg = DER.sequence([DER.oid(Self.oidSHA256), DER.nullValue()])
        let attrs = Self.signedAttributes(contentDigest: Hash.sha256(content), signingTime: signingTime)

        // Si firma la codifica DER con tag SET (0x31); nel SignerInfo va con tag [0] IMPLICIT (0xA0).
        let attrsAsSet = DER.set(attrs)
        let signature = try sign(Data(attrsAsSet))
        var attrsImplicit = attrsAsSet
        attrsImplicit[0] = DER.contextSpecific(0)

        let signerInfo = DER.sequence([
            DER.integer(1),
            DER.sequence([signerCertificate.issuerDER, signerCertificate.serialNumberDER]),
            sha256Alg,
            attrsImplicit,
            DER.sequence([DER.oid(Self.oidRSAEncryption), DER.nullValue()]),
            DER.octetString([UInt8](signature)),
        ])

        let certs = ([signerCertificate] + chain).flatMap { [UInt8]($0.der) }
        let signedData = DER.sequence([
            DER.integer(1),
            DER.set([sha256Alg]),
            DER.sequence([DER.oid(Self.oidData)]),
            DER.tlv(DER.contextSpecific(0), certs),
            DER.set([signerInfo]),
        ])

        let contentInfo = DER.sequence([
            DER.oid(Self.oidSignedData),
            DER.tlv(DER.contextSpecific(0), signedData),
        ])
        return Data(contentInfo)
    }
}
