import Foundation

/// Dati di una carta necessari per costruire il pass.
public struct PassContent: Sendable {
    public var serialNumber: String
    public var storeName: String
    public var holder: String
    public var cardNumber: String
    public var codeFormat: CodeFormat
    public var codeValue: String
    public var background: RGBColor
    public var foreground: RGBColor
    /// false = solo il logo in alto (utile se il logo personalizzato contiene già il nome).
    public var showStoreNameNextToLogo: Bool

    public init(serialNumber: String, storeName: String, holder: String, cardNumber: String,
                codeFormat: CodeFormat, codeValue: String, background: RGBColor, foreground: RGBColor,
                showStoreNameNextToLogo: Bool = true) {
        self.serialNumber = serialNumber
        self.storeName = storeName
        self.holder = holder
        self.cardNumber = cardNumber
        self.codeFormat = codeFormat
        self.codeValue = codeValue
        self.background = background
        self.foreground = foreground
        self.showStoreNameNextToLogo = showStoreNameNextToLogo
    }
}

public struct PassIdentity: Sendable {
    public var passTypeIdentifier: String
    public var teamIdentifier: String
    public init(passTypeIdentifier: String, teamIdentifier: String) {
        self.passTypeIdentifier = passTypeIdentifier
        self.teamIdentifier = teamIdentifier
    }
}

public enum PassBuildError: Error, LocalizedError {
    case missingIdentity
    case emptyCode
    case invalidCharacters
    case missingIcon

    public var errorDescription: String? {
        switch self {
        case .missingIdentity: return "Pass Type ID o Team ID mancanti: configurali nelle Impostazioni."
        case .emptyCode: return "Il valore del codice è vuoto."
        case .invalidCharacters: return "Il codice contiene caratteri non rappresentabili in un codice a barre Code 128 (solo caratteri latini)."
        case .missingIcon: return "Manca l'icona del pass (icon.png)."
        }
    }
}

public enum PassBuilder {
    /// Genera il contenuto di pass.json (tipo storeCard).
    public static func passJSON(_ c: PassContent, identity: PassIdentity) throws -> Data {
        guard !identity.passTypeIdentifier.isEmpty, !identity.teamIdentifier.isEmpty else {
            throw PassBuildError.missingIdentity
        }
        let code = c.codeValue
        guard !code.isEmpty else { throw PassBuildError.emptyCode }

        let wallet = c.codeFormat.walletFormat
        let encoding = wallet == .code128 ? "iso-8859-1" : "utf-8"
        if wallet == .code128, code.data(using: .isoLatin1) == nil { throw PassBuildError.invalidCharacters }

        let store = c.storeName.trimmingCharacters(in: .whitespaces).isEmpty ? "Carta fedeltà" : c.storeName
        let number = c.cardNumber.isEmpty ? code : c.cardNumber
        let barcode: [String: Any] = [
            "format": wallet.rawValue,
            "message": code,
            "messageEncoding": encoding,
            "altText": number,
        ]

        var storeCard: [String: Any] = [
            "primaryFields": [["key": "number", "label": "NUMERO CARTA", "value": number]],
            "backFields": [
                ["key": "code", "label": "Contenuto del codice (\(c.codeFormat.displayName))", "value": code],
                ["key": "info", "label": "Nota", "value": "Pass creato in locale con Carte Wallet a partire da uno screenshot."],
            ],
        ]
        let holder = c.holder.trimmingCharacters(in: .whitespaces)
        if !holder.isEmpty {
            storeCard["secondaryFields"] = [["key": "holder", "label": "TITOLARE", "value": holder]]
        }

        let label = c.foreground
        var json: [String: Any] = [
            "formatVersion": 1,
            "passTypeIdentifier": identity.passTypeIdentifier,
            "teamIdentifier": identity.teamIdentifier,
            "serialNumber": c.serialNumber,
            "organizationName": store,
            "description": "Carta \(store)",
            "backgroundColor": c.background.cssRGB,
            "foregroundColor": c.foreground.cssRGB,
            "labelColor": label.cssRGB,
            "barcodes": [barcode],
            "barcode": barcode, // chiave legacy per iOS molto vecchi
            "storeCard": storeCard,
            "sharingProhibited": true,
        ]
        if c.showStoreNameNextToLogo { json["logoText"] = store }
        return try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
    }

    /// manifest.json: SHA-1 esadecimale di ogni file del pass.
    public static func manifest(for files: [String: Data]) throws -> Data {
        var m: [String: String] = [:]
        for (name, data) in files { m[name] = Hash.hex(Hash.sha1(data)) }
        return try JSONSerialization.data(withJSONObject: m, options: [.prettyPrinted, .sortedKeys])
    }

    /// Assembla il .pkpass: pass.json + immagini + manifest.json + signature (ZIP).
    public static func package(passJSON: Data, images: [String: Data], signer: CMSSigner,
                               signingTime: Date = Date()) throws -> Data {
        guard images["icon.png"] != nil else { throw PassBuildError.missingIcon }
        var files = images
        files["pass.json"] = passJSON
        let manifest = try manifest(for: files)
        let signature = try signer.signDetached(manifest, signingTime: signingTime)

        var zip = ZipWriter()
        for name in files.keys.sorted() { zip.add(name, files[name]!) }
        zip.add("manifest.json", manifest)
        zip.add("signature", signature)
        return zip.finalize()
    }
}
