import Foundation

/// Formato del backup JSON della libreria (portabile tra telefoni).
public struct LibraryBackup: Codable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var exportedAt: Date
    public var cards: [Card]

    public struct Card: Codable, Sendable {
        public var id: UUID
        public var storeName: String
        public var holder: String
        public var cardNumber: String
        public var codeFormat: CodeFormat
        public var codeValue: String
        public var backgroundHex: String
        public var foregroundHex: String
        public var createdAt: Date
        public var sortIndex: Int
        public var passSerial: String
        public var notes: String?
        /// Screenshot originale (PNG/JPEG) in base64, opzionale.
        public var screenshot: Data?
        /// Personalizzazione (assenti nei backup creati prima della funzione).
        public var logoImage: Data?
        public var logoSymbol: String?
        public var stripImage: Data?
        public var hideStoreName: Bool?

        public init(id: UUID, storeName: String, holder: String, cardNumber: String, codeFormat: CodeFormat,
                    codeValue: String, backgroundHex: String, foregroundHex: String, createdAt: Date,
                    sortIndex: Int, passSerial: String, notes: String?, screenshot: Data?,
                    logoImage: Data? = nil, logoSymbol: String? = nil, stripImage: Data? = nil,
                    hideStoreName: Bool? = nil) {
            self.id = id; self.storeName = storeName; self.holder = holder; self.cardNumber = cardNumber
            self.codeFormat = codeFormat; self.codeValue = codeValue; self.backgroundHex = backgroundHex
            self.foregroundHex = foregroundHex; self.createdAt = createdAt; self.sortIndex = sortIndex
            self.passSerial = passSerial; self.notes = notes; self.screenshot = screenshot
            self.logoImage = logoImage; self.logoSymbol = logoSymbol; self.stripImage = stripImage
            self.hideStoreName = hideStoreName
        }
    }

    public init(cards: [Card], exportedAt: Date = Date()) {
        self.version = Self.currentVersion
        self.exportedAt = exportedAt
        self.cards = cards
    }

    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(self)
    }

    public static func decode(_ data: Data) throws -> LibraryBackup {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        let b = try d.decode(LibraryBackup.self, from: data)
        guard b.version <= currentVersion else { throw BackupError.newerVersion(b.version) }
        return b
    }
}

public enum BackupError: Error, LocalizedError {
    case newerVersion(Int)
    public var errorDescription: String? {
        switch self {
        case .newerVersion(let v): return "Backup creato da una versione più recente dell'app (v\(v)). Aggiorna l'app."
        }
    }
}
