import PassKit
import SwiftData
import SwiftUI
import WalletCore

/// Origine del flusso rapido.
enum QuickAddSource {
    case image(Data)
    case scanned(payload: String, format: CodeFormat, photo: UIImage?)
}

struct QuickAddItem: Identifiable {
    let id = UUID()
    let source: QuickAddSource
}

/// Flusso fisso: legge il codice → salva la carta → firma il pass → "Aggiungi a Wallet".
/// Nessuna domanda, salvo quando nell'immagine non c'è nessun codice leggibile.
struct QuickAddView: View {
    let source: QuickAddSource
    var onShowCard: ((Card) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \Card.sortIndex) private var cards: [Card]

    private enum Stage {
        case reading, signing, wallet(PKPass), done, failed(String), manual(Data?)
    }

    @State private var stage: Stage = .reading
    @State private var card: Card?
    @State private var started = false
    @State private var showCustomize = false

    var body: some View {
        Group {
            switch stage {
            case .reading:
                progress("Leggo il codice…", systemImage: "barcode.viewfinder")
            case .signing:
                progress("Firmo il pass…", systemImage: "signature")
            case .wallet(let pass):
                AddPassSheet(pass: pass) { walletClosed(pass) }
                    .ignoresSafeArea()
            case .done:
                resultView(title: "Carta pronta", systemImage: "checkmark.circle.fill", tint: .green,
                           message: "La carta è salvata nell'app e in Apple Wallet.")
            case .failed(let message):
                resultView(title: "Carta salvata, pass non creato", systemImage: "exclamationmark.triangle.fill",
                           tint: .orange, message: message, retry: true)
            case .manual(let data):
                ImportFlowView(request: ImportRequest(imageData: data)) { saved in onShowCard?(saved) }
            }
        }
        .interactiveDismissDisabled(isBusy)
        .sheet(isPresented: $showCustomize, onDismiss: {
            // Dopo la personalizzazione rifirmo il pass: se è già in Wallet viene aggiornato.
            if let card, card.walletPassOutdated { Task { await sign() } }
        }) {
            if let card { CardEditSheet(card: card) }
        }
        .task {
            guard !started else { return }
            started = true
            await run()
        }
    }

    private var isBusy: Bool {
        switch stage {
        case .reading, .signing: return true
        default: return false
        }
    }

    private func progress(_ text: String, systemImage: String) -> some View {
        VStack(spacing: 18) {
            Image(systemName: systemImage).font(.system(size: 44)).foregroundStyle(.tint)
            ProgressView()
            Text(text).font(.headline)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func resultView(title: String, systemImage: String, tint: Color, message: String,
                            retry: Bool = false) -> some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: systemImage).font(.system(size: 56)).foregroundStyle(tint)
            Text(title).font(.title2.bold())
            if let card { CardPreview(card: card, compact: true).padding(.horizontal) }
            Text(message).font(.callout).multilineTextAlignment(.center).padding(.horizontal)
            Spacer()
            if card != nil {
                Button { showCustomize = true } label: {
                    Label("Personalizza (logo, foto, colori)", systemImage: "paintbrush")
                }
                .buttonStyle(.bordered).controlSize(.large)
            }
            if retry {
                Button("Riprova a firmare") { Task { await sign() } }
                    .buttonStyle(.borderedProminent).controlSize(.large)
            }
            Button("Fine") {
                dismiss()
                if let card { onShowCard?(card) }
            }
            .buttonStyle(.bordered).controlSize(.large)
        }
        .padding()
    }

    // MARK: Pipeline

    private func run() async {
        let payload: String
        let format: CodeFormat
        let image: UIImage?
        let imageData: Data?

        switch source {
        case .image(let data):
            guard let img = UIImage(data: data) else { stage = .manual(nil); return }
            imageData = data
            image = img
            let codes = (try? await BarcodeScannerService.detectCodes(in: img)) ?? []
            // Il codice più grande nell'immagine è quasi sempre quello della carta.
            guard let best = codes.first else { stage = .manual(data); return }
            payload = best.payload
            format = best.format
        case .scanned(let p, let f, let photo):
            payload = p
            format = f
            image = photo
            imageData = photo?.jpegData(compressionQuality: 0.85)
        }

        let lines = image != nil ? await BarcodeScannerService.recognizeText(in: image!) : []
        let s = CardTextHeuristics.suggestions(from: lines, codePayload: payload)
        let bg = s.colorHex.flatMap(RGBColor.init(hex:)) ?? RGBColor(hex: "#1E7B34")!

        // Se il codice c'è già nella libreria, aggiorna quella carta invece di duplicarla.
        let target: Card
        if let existing = cards.first(where: { $0.codeValue == payload }) {
            target = existing
            if let imageData { target.screenshot = imageData }
            target.updatedAt = Date()
        } else {
            target = Card(storeName: s.storeName ?? "Carta fedeltà", holder: s.holder ?? "",
                          cardNumber: s.cardNumber.flatMap { $0 == payload ? nil : $0 } ?? "",
                          codeFormat: format, codeValue: payload,
                          backgroundHex: bg.hex, foregroundHex: bg.contrastingText.hex,
                          sortIndex: (cards.map(\.sortIndex).max() ?? -1) + 1,
                          screenshot: imageData,
                          looksDynamic: s.looksDynamic || CardTextHeuristics.looksLikeToken(payload))
            context.insert(target)
        }
        try? context.save()
        card = target
        await sign()
    }

    private func sign() async {
        guard let card else { return }
        stage = .signing
        let content = card.passContent
        let artwork = card.artwork
        do {
            let data = try await Task.detached(priority: .userInitiated) {
                try WalletService.buildPass(content, artwork: artwork).data
            }.value
            let pass = try WalletService.makePKPass(data)
            if WalletService.replaceIfPresent(pass) {
                card.walletSyncedAt = Date()
                stage = .done
            } else if WalletService.canAddPasses {
                stage = .wallet(pass)
            } else {
                stage = .failed(WalletError.walletUnavailable.localizedDescription)
            }
        } catch {
            stage = .failed(error.localizedDescription
                + "\n\nPuoi comunque usare la carta dall'app con \"Mostra in cassa\".")
        }
    }

    private func walletClosed(_ pass: PKPass) {
        if PKPassLibrary().containsPass(pass) {
            card?.walletSyncedAt = Date()
            stage = .done
        } else {
            stage = .failed("Il pass non è stato aggiunto a Wallet. Puoi riprovare quando vuoi dalla scheda della carta.")
        }
    }
}
