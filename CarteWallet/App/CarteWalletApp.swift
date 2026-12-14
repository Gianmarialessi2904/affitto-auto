import SwiftData
import SwiftUI

@main
struct CarteWalletApp: App {
    init() {
        // Importa eventuali certificati inclusi nell'app in fase di build (uso personale).
        CertificateStore.bootstrapFromBundle()
    }

    var body: some Scene {
        WindowGroup {
            CardListView()
        }
        .modelContainer(for: Card.self)
    }
}

/// Richiesta di import: da immagine (screenshot) o manuale; opzionalmente aggiorna una carta esistente.
struct ImportRequest: Identifiable {
    let id = UUID()
    var imageData: Data?
    var existingCard: Card?
}

/// Luminosità al massimo nella schermata cassa, ripristinata all'uscita.
@MainActor
enum ScreenBrightness {
    private static var saved: CGFloat?

    private static var screen: UIScreen? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.screen
    }

    static func boost() {
        guard let s = screen else { return }
        if saved == nil { saved = s.brightness }
        s.brightness = 1.0
        UIApplication.shared.isIdleTimerDisabled = true
    }

    static func restore() {
        if let v = saved, let s = screen { s.brightness = v }
        saved = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }
}
