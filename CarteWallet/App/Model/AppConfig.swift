import Foundation

/// Impostazioni configurabili (UserDefaults), con default presi da Info.plist
/// (che a sua volta li riceve da Config/Local.xcconfig in fase di build).
enum AppConfig {
    static let passTypeIDKey = "passTypeIdentifier"
    static let teamIDKey = "teamIdentifier"
    static let includeScreenshotsInBackupKey = "includeScreenshotsInBackup"

    private static func info(_ key: String) -> String {
        let v = (Bundle.main.object(forInfoDictionaryKey: key) as? String) ?? ""
        return v.hasPrefix("$(") ? "" : v
    }

    static var defaultPassTypeID: String { info("CWPassTypeID") }
    static var defaultTeamID: String { info("CWTeamID") }

    /// Valore impostato a mano dall'utente (vuoto = usa quello del certificato).
    static var passTypeIDOverride: String { UserDefaults.standard.string(forKey: passTypeIDKey) ?? "" }
    static var teamIDOverride: String { UserDefaults.standard.string(forKey: teamIDKey) ?? "" }
}
