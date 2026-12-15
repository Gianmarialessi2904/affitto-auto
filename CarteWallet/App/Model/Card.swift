import Foundation
import SwiftData
import SwiftUI
import WalletCore

/// Una carta fedeltà salvata sul dispositivo.
@Model
final class Card {
    @Attribute(.unique) var id: UUID
    var storeName: String
    var holder: String
    var cardNumber: String
    var codeFormatRaw: String
    var codeValue: String
    var backgroundHex: String
    var foregroundHex: String
    var createdAt: Date
    var updatedAt: Date
    var sortIndex: Int
    /// Serial number del pass Wallet: resta uguale tra una rigenerazione e l'altra,
    /// così Wallet aggiorna il pass esistente invece di crearne uno nuovo.
    var passSerial: String
    var notes: String?
    var looksDynamic: Bool
    /// Data dell'ultima aggiunta/aggiornamento in Wallet.
    var walletSyncedAt: Date?
    @Attribute(.externalStorage) var screenshot: Data?
    // Personalizzazione
    /// Logo caricato dall'utente (PNG ridimensionato).
    @Attribute(.externalStorage) var logoImage: Data?
    /// In alternativa al logo: un'icona di sistema (nome SF Symbol).
    var logoSymbol: String?
    /// Immagine a tutta larghezza dietro il numero (strip del pass Wallet).
    @Attribute(.externalStorage) var stripImage: Data?
    var hideStoreName: Bool = false

    init(id: UUID = UUID(), storeName: String, holder: String = "", cardNumber: String,
         codeFormat: CodeFormat, codeValue: String, backgroundHex: String, foregroundHex: String,
         sortIndex: Int, screenshot: Data? = nil, looksDynamic: Bool = false, notes: String? = nil,
         passSerial: String = UUID().uuidString, createdAt: Date = Date()) {
        self.id = id
        self.storeName = storeName
        self.holder = holder
        self.cardNumber = cardNumber
        self.codeFormatRaw = codeFormat.rawValue
        self.codeValue = codeValue
        self.backgroundHex = backgroundHex
        self.foregroundHex = foregroundHex
        self.createdAt = createdAt
        self.updatedAt = createdAt
        self.sortIndex = sortIndex
        self.passSerial = passSerial
        self.notes = notes
        self.looksDynamic = looksDynamic
        self.walletSyncedAt = nil
        self.screenshot = screenshot
    }
}

extension Card {
    var codeFormat: CodeFormat {
        get { CodeFormat(rawValue: codeFormatRaw) ?? .code128 }
        set { codeFormatRaw = newValue.rawValue }
    }

    var background: RGBColor { RGBColor(hex: backgroundHex) ?? RGBColor(r: 0.2, g: 0.5, b: 0.3) }
    var foreground: RGBColor { RGBColor(hex: foregroundHex) ?? .white }

    var displayNumber: String { cardNumber.isEmpty ? codeValue : cardNumber }

    /// Il pass in Wallet è più vecchio dell'ultima modifica.
    var walletPassOutdated: Bool {
        guard let synced = walletSyncedAt else { return false }
        return updatedAt > synced
    }

    var passContent: PassContent {
        PassContent(serialNumber: passSerial, storeName: storeName, holder: holder, cardNumber: cardNumber,
                    codeFormat: codeFormat, codeValue: codeValue, background: background, foreground: foreground,
                    showStoreNameNextToLogo: !hideStoreName)
    }

    var artwork: CardArtwork {
        CardArtwork(logoImage: logoImage, logoSymbol: logoSymbol, stripImage: stripImage)
    }

    func apply(_ d: CardDraft) {
        storeName = d.storeName.trimmingCharacters(in: .whitespacesAndNewlines)
        holder = d.holder.trimmingCharacters(in: .whitespacesAndNewlines)
        cardNumber = d.cardNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        codeFormat = d.codeFormat
        codeValue = d.codeValue.trimmingCharacters(in: .whitespacesAndNewlines)
        backgroundHex = d.background.hex
        foregroundHex = d.foreground.hex
        notes = d.notes.isEmpty ? nil : d.notes
        looksDynamic = d.looksDynamic
        if let s = d.screenshot { screenshot = s }
        logoImage = d.artwork.logoImage
        logoSymbol = d.artwork.logoSymbol
        stripImage = d.artwork.stripImage
        hideStoreName = d.hideStoreName
        updatedAt = Date()
    }

    var backupRecord: LibraryBackup.Card {
        LibraryBackup.Card(id: id, storeName: storeName, holder: holder, cardNumber: cardNumber,
                           codeFormat: codeFormat, codeValue: codeValue, backgroundHex: backgroundHex,
                           foregroundHex: foregroundHex, createdAt: createdAt, sortIndex: sortIndex,
                           passSerial: passSerial, notes: notes, screenshot: screenshot,
                           logoImage: logoImage, logoSymbol: logoSymbol, stripImage: stripImage,
                           hideStoreName: hideStoreName)
    }

    func applyCustomization(from b: LibraryBackup.Card) {
        logoImage = b.logoImage
        logoSymbol = b.logoSymbol
        stripImage = b.stripImage
        hideStoreName = b.hideStoreName ?? false
    }

    convenience init(backup b: LibraryBackup.Card) {
        self.init(id: b.id, storeName: b.storeName, holder: b.holder, cardNumber: b.cardNumber,
                  codeFormat: b.codeFormat, codeValue: b.codeValue, backgroundHex: b.backgroundHex,
                  foregroundHex: b.foregroundHex, sortIndex: b.sortIndex, screenshot: b.screenshot,
                  notes: b.notes, passSerial: b.passSerial, createdAt: b.createdAt)
        applyCustomization(from: b)
    }
}

/// Bozza modificabile di una carta (usata da import ed editor prima del salvataggio).
struct CardDraft: Equatable {
    var storeName = ""
    var holder = ""
    var cardNumber = ""
    var codeFormat: CodeFormat = .qr
    var codeValue = ""
    var background = RGBColor(hex: "#1E7B34")!
    var foreground = RGBColor.white
    var notes = ""
    var looksDynamic = false
    var screenshot: Data?
    var artwork = CardArtwork()
    var hideStoreName = false

    init() {}

    init(card: Card) {
        storeName = card.storeName
        holder = card.holder
        cardNumber = card.cardNumber
        codeFormat = card.codeFormat
        codeValue = card.codeValue
        background = card.background
        foreground = card.foreground
        notes = card.notes ?? ""
        looksDynamic = card.looksDynamic
        screenshot = nil
        artwork = card.artwork
        hideStoreName = card.hideStoreName
    }

    /// Errore di validazione del codice, se il valore non è codificabile nel formato scelto.
    var codeError: String? {
        let v = codeValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.isEmpty { return "Inserisci il valore del codice." }
        do {
            _ = try LinearBarcode.modules(for: codeFormat, value: v)
        } catch {
            return error.localizedDescription
        }
        if codeFormat.walletFormat == .code128, v.data(using: .isoLatin1) == nil {
            return "Il codice contiene caratteri non supportati."
        }
        return nil
    }

    var isValid: Bool { codeError == nil }
}

/// Personalizzazione grafica: logo (foto o icona) e immagine di sfondo.
struct CardArtwork: Equatable, Sendable {
    var logoImage: Data?
    var logoSymbol: String?
    var stripImage: Data?

    enum LogoKind: String, CaseIterable, Identifiable {
        case initial = "Iniziale", symbol = "Icona", photo = "Foto"
        var id: String { rawValue }
    }

    var logoKind: LogoKind {
        if logoImage != nil { return .photo }
        if logoSymbol != nil { return .symbol }
        return .initial
    }
}

extension RGBColor {
    var color: Color { Color(red: r, green: g, blue: b) }

    init(_ color: Color) {
        let ui = UIColor(color)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(r: Double(r), g: Double(g), b: Double(b))
    }
}
