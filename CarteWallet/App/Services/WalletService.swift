import Foundation
import PassKit
import Security
import SwiftUI
import WalletCore

/// Costruzione, firma e aggiunta dei pass ad Apple Wallet. Tutto avviene sul dispositivo.
enum WalletService {
    static var canAddPasses: Bool { PKAddPassesViewController.canAddPasses() }

    static func identity(for cert: X509Certificate) -> PassIdentity {
        // I valori del certificato hanno la precedenza: se non coincidono, iOS rifiuta il pass.
        let passType = cert.passTypeIdentifier
            ?? AppConfig.passTypeIDOverride.nonEmpty ?? AppConfig.defaultPassTypeID
        let team = cert.teamIdentifier
            ?? AppConfig.teamIDOverride.nonEmpty ?? AppConfig.defaultTeamID
        return PassIdentity(passTypeIdentifier: passType, teamIdentifier: team)
    }

    /// Genera il file .pkpass firmato per i dati indicati.
    static func buildPass(_ content: PassContent, artwork: CardArtwork = CardArtwork()) throws -> (data: Data, identity: PassIdentity) {
        let material = try CertificateStore.loadMaterial()
        let passIdentity = identity(for: material.certificate)
        let json = try PassBuilder.passJSON(content, identity: passIdentity)
        let images = PassImageRenderer.images(storeName: content.storeName, background: content.background,
                                              foreground: content.foreground, artwork: artwork)
        let signer = CMSSigner(signerCertificate: material.certificate, chain: [material.wwdr]) { message in
            var error: Unmanaged<CFError>?
            guard let sig = SecKeyCreateSignature(material.privateKey, .rsaSignatureMessagePKCS1v15SHA256,
                                                  message as CFData, &error) as Data? else {
                throw SigningError.signFailed(error?.takeRetainedValue().localizedDescription ?? "errore sconosciuto")
            }
            return sig
        }
        let data = try PassBuilder.package(passJSON: json, images: images, signer: signer)
        return (data, passIdentity)
    }

    static func makePKPass(_ data: Data) throws -> PKPass {
        do {
            return try PKPass(data: data)
        } catch {
            throw WalletError.invalidPass(error.localizedDescription)
        }
    }

    /// Se il pass è già in Wallet e l'app ha l'entitlement, lo aggiorna senza chiedere.
    static func replaceIfPresent(_ pass: PKPass) -> Bool {
        let library = PKPassLibrary()
        guard library.containsPass(pass) else { return false }
        return library.replacePass(with: pass)
    }

    static func isInWallet(passTypeIdentifier: String, serialNumber: String) -> Bool {
        PKPassLibrary().pass(withPassTypeIdentifier: passTypeIdentifier, serialNumber: serialNumber) != nil
    }

    /// Scrive il .pkpass in una cartella temporanea (per condividerlo o salvarlo in File).
    static func exportFile(_ data: Data, name: String) throws -> URL {
        let safe = name.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe.isEmpty ? "carta" : safe).pkpass")
        try data.write(to: url, options: .atomic)
        return url
    }
}

enum WalletError: Error, LocalizedError {
    case invalidPass(String)
    case walletUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidPass(let m):
            return "iOS ha rifiutato il pass (\(m)). Controlla che Pass Type ID e Team ID coincidano con il certificato e che il certificato WWDR sia quello giusto."
        case .walletUnavailable:
            return "Apple Wallet non è disponibile su questo dispositivo."
        }
    }
}

extension String {
    var nonEmpty: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}

// MARK: - SwiftUI

/// Presenta il foglio di sistema "Aggiungi a Wallet".
struct AddPassSheet: UIViewControllerRepresentable {
    let pass: PKPass
    var onFinish: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> UIViewController {
        guard let vc = PKAddPassesViewController(pass: pass) else { return UIViewController() }
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}

    final class Coordinator: NSObject, PKAddPassesViewControllerDelegate {
        let onFinish: () -> Void
        init(onFinish: @escaping () -> Void) { self.onFinish = onFinish }
        func addPassesViewControllerDidFinish(_ controller: PKAddPassesViewController) { onFinish() }
    }
}

/// Pulsante ufficiale "Aggiungi ad Apple Wallet".
struct AddToWalletButton: UIViewRepresentable {
    var action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    func makeUIView(context: Context) -> PKAddPassButton {
        let b = PKAddPassButton(addPassButtonStyle: .black)
        b.addTarget(context.coordinator, action: #selector(Coordinator.tap), for: .touchUpInside)
        return b
    }

    func updateUIView(_ uiView: PKAddPassButton, context: Context) {
        context.coordinator.action = action
    }

    final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func tap() { action() }
    }
}

/// Foglio di condivisione di sistema.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
