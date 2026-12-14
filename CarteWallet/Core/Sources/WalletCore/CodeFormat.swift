import Foundation

/// Formato del codice di una carta. Il rawValue è stabile (usato nel database e nei backup).
public enum CodeFormat: String, CaseIterable, Codable, Identifiable, Sendable {
    case qr, ean13, ean8, upca, upce, code128, code39, code93, itf, codabar, pdf417, aztec, dataMatrix

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .qr: return "QR code"
        case .ean13: return "EAN-13"
        case .ean8: return "EAN-8"
        case .upca: return "UPC-A"
        case .upce: return "UPC-E"
        case .code128: return "Code 128"
        case .code39: return "Code 39"
        case .code93: return "Code 93"
        case .itf: return "ITF (Interleaved 2 of 5)"
        case .codabar: return "Codabar"
        case .pdf417: return "PDF417"
        case .aztec: return "Aztec"
        case .dataMatrix: return "Data Matrix"
        }
    }

    public var is2D: Bool { [.qr, .pdf417, .aztec, .dataMatrix].contains(self) }

    /// Formati che l'utente può scegliere nell'inserimento manuale (quelli che sappiamo disegnare).
    public static let manualChoices: [CodeFormat] = [.qr, .ean13, .ean8, .upca, .code128, .code39, .itf, .pdf417, .aztec]

    /// Formati Apple Wallet (PKBarcodeFormat). Wallet ne supporta solo quattro.
    public enum WalletFormat: String, Sendable {
        case qr = "PKBarcodeFormatQR"
        case pdf417 = "PKBarcodeFormatPDF417"
        case aztec = "PKBarcodeFormatAztec"
        case code128 = "PKBarcodeFormatCode128"
    }

    public var walletFormat: WalletFormat {
        switch self {
        case .qr, .dataMatrix: return .qr
        case .pdf417: return .pdf417
        case .aztec: return .aztec
        default: return .code128
        }
    }

    /// false se Wallet mostrerà il codice in un formato diverso dall'originale.
    public var walletFormatIsExact: Bool {
        switch self {
        case .qr, .pdf417, .aztec, .code128: return true
        default: return false
        }
    }

    public var walletConversionNote: String? {
        guard !walletFormatIsExact else { return nil }
        return "Apple Wallet non supporta \(displayName): nel pass il codice sarà mostrato come "
            + (walletFormat == .qr ? "QR code" : "Code 128")
            + " con lo stesso contenuto. Molte casse lo accettano, ma non tutte: in quel caso usa la schermata cassa dell'app, che mostra il formato originale."
    }
}

// MARK: - Colori

public struct RGBColor: Equatable, Codable, Sendable {
    public var r: Double, g: Double, b: Double

    public init(r: Double, g: Double, b: Double) { self.r = r; self.g = g; self.b = b }

    public init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        r = Double((v >> 16) & 0xFF) / 255
        g = Double((v >> 8) & 0xFF) / 255
        b = Double(v & 0xFF) / 255
    }

    private static func byte(_ x: Double) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }

    public var hex: String { String(format: "#%02X%02X%02X", Self.byte(r), Self.byte(g), Self.byte(b)) }
    /// Formato richiesto da pass.json.
    public var cssRGB: String { "rgb(\(Self.byte(r)), \(Self.byte(g)), \(Self.byte(b)))" }

    public var luminance: Double { 0.2126 * r + 0.7152 * g + 0.0722 * b }
    /// Bianco o nero, il più leggibile su questo colore di sfondo.
    public var contrastingText: RGBColor { luminance > 0.55 ? .black : .white }

    public static let white = RGBColor(r: 1, g: 1, b: 1)
    public static let black = RGBColor(r: 0, g: 0, b: 0)
}
