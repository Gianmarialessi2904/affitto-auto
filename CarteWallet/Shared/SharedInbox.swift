import Foundation

/// Cartella condivisa (App Group) dove la Share Extension deposita le immagini
/// ricevute da altre app; l'app principale le preleva all'apertura.
enum SharedInbox {
    static var appGroupID: String? {
        guard let id = Bundle.main.object(forInfoDictionaryKey: "CWAppGroup") as? String,
              !id.isEmpty, !id.hasPrefix("$(") else { return nil }
        return id
    }

    static var directory: URL? {
        guard let id = appGroupID,
              let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) else { return nil }
        let dir = base.appendingPathComponent("Inbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @discardableResult
    static func save(_ data: Data, fileExtension: String = "png") throws -> URL {
        guard let dir = directory else { throw InboxError.unavailable }
        let url = dir.appendingPathComponent("\(Date().timeIntervalSince1970)-\(UUID().uuidString).\(fileExtension)")
        try data.write(to: url, options: .atomic)
        return url
    }

    static func pending() -> [URL] {
        guard let dir = directory,
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        else { return [] }
        return files.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Legge e rimuove la prima immagine in attesa.
    static func popFirst() -> Data? {
        guard let url = pending().first else { return nil }
        defer { try? FileManager.default.removeItem(at: url) }
        return try? Data(contentsOf: url)
    }

    enum InboxError: Error, LocalizedError {
        case unavailable
        var errorDescription: String? {
            "Cartella condivisa non disponibile: controlla che l'App Group sia attivo per app ed estensione."
        }
    }
}
