import PassKit
import PhotosUI
import SwiftData
import SwiftUI
import WalletCore

struct CardDetailView: View {
    @Bindable var card: Card
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var showCheckout = false
    @State private var showEdit = false
    @State private var confirmDelete = false
    @State private var isBuilding = false
    @State private var pendingPass: PassItem?
    @State private var shareURL: IdentifiableURL?
    @State private var errorMessage: String?
    @State private var infoMessage: String?
    @State private var showPhotoPicker = false
    @State private var photoItem: PhotosPickerItem?
    @State private var importRequest: ImportRequest?

    struct PassItem: Identifiable {
        let id = UUID()
        let pass: PKPass
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                CardPreview(card: card)

                if card.walletPassOutdated {
                    NoticeView(text: "Hai modificato la carta dopo averla aggiunta a Wallet: tocca \"Aggiungi ad Apple Wallet\" per aggiornare il pass.",
                               systemImage: "arrow.triangle.2.circlepath", tint: .blue)
                }

                Button { showCheckout = true } label: {
                    VStack(spacing: 8) {
                        BarcodeView(format: card.codeFormat, value: card.codeValue)
                            .frame(height: card.codeFormat.is2D ? 220 : 120)
                        Text(card.displayNumber).font(.title3.monospaced()).foregroundStyle(.black)
                    }
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.secondary.opacity(0.2)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Codice della carta. Tocca per mostrarlo in cassa a tutto schermo.")

                Button { showCheckout = true } label: {
                    Label("Mostra in cassa", systemImage: "barcode.viewfinder").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                if WalletService.canAddPasses {
                    AddToWalletButton { addToWallet() }
                        .frame(height: 50)
                        .disabled(isBuilding)
                        .accessibilityLabel("Aggiungi ad Apple Wallet")
                }
                if isBuilding { ProgressView("Firma del pass in corso…") }

                if let note = card.codeFormat.walletConversionNote {
                    NoticeView(text: note, systemImage: "info.circle.fill", tint: .blue)
                }
                if card.looksDynamic { NoticeView(text: Notices.dynamicCode) }
                if let notes = card.notes, !notes.isEmpty {
                    Text(notes).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding()
        }
        .navigationTitle(card.storeName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Modifica e personalizza", systemImage: "paintbrush") { showEdit = true }
                    Button("Aggiorna da nuovo screenshot", systemImage: "photo.badge.arrow.down") { showPhotoPicker = true }
                    Button("Esporta file .pkpass", systemImage: "square.and.arrow.up") { exportPass() }
                    Divider()
                    Button("Elimina", systemImage: "trash", role: .destructive) { confirmDelete = true }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("Azioni")
            }
        }
        .fullScreenCover(isPresented: $showCheckout) { CheckoutView(card: card) }
        .sheet(isPresented: $showEdit, onDismiss: {
            // Personalizzazione cambiata e pass già in Wallet: lo aggiorno subito.
            if card.walletPassOutdated { addToWallet() }
        }) { CardEditSheet(card: card) }
        .sheet(item: $pendingPass) { item in
            AddPassSheet(pass: item.pass) {
                if PKPassLibrary().containsPass(item.pass) { card.walletSyncedAt = Date() }
                pendingPass = nil
            }
            .ignoresSafeArea()
        }
        .sheet(item: $shareURL) { ShareSheet(items: [$0.url]) }
        .sheet(item: $importRequest) { ImportFlowView(request: $0) }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    importRequest = ImportRequest(imageData: data, existingCard: card)
                }
                photoItem = nil
            }
        }
        .confirmationDialog("Eliminare la carta \(card.storeName)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Elimina", role: .destructive) {
                context.delete(card)
                try? context.save()
                dismiss()
            }
        } message: {
            Text("Il pass eventualmente aggiunto ad Apple Wallet resta in Wallet: puoi rimuoverlo da lì.")
        }
        .alert("Impossibile creare il pass", isPresented: Binding(presenting: $errorMessage)) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
        .alert("Fatto", isPresented: Binding(presenting: $infoMessage)) {
            Button("OK", role: .cancel) {}
        } message: { Text(infoMessage ?? "") }
    }

    private func buildPassData() async throws -> Data {
        let content = card.passContent
        let artwork = card.artwork
        return try await Task.detached(priority: .userInitiated) {
            try WalletService.buildPass(content, artwork: artwork).data
        }.value
    }

    private func addToWallet() {
        guard !isBuilding else { return }
        isBuilding = true
        Task {
            defer { isBuilding = false }
            do {
                let pass = try WalletService.makePKPass(try await buildPassData())
                if WalletService.replaceIfPresent(pass) {
                    card.walletSyncedAt = Date()
                    infoMessage = "Pass aggiornato in Apple Wallet."
                } else {
                    pendingPass = PassItem(pass: pass)
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func exportPass() {
        isBuilding = true
        Task {
            defer { isBuilding = false }
            do {
                let data = try await buildPassData()
                shareURL = IdentifiableURL(url: try WalletService.exportFile(data, name: card.storeName))
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

/// Schermata cassa: fondo bianco, codice grande, luminosità al massimo.
struct CheckoutView: View {
    let card: Card
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()
            VStack(spacing: 24) {
                Text(card.storeName).font(.title2.bold()).foregroundStyle(.black)
                Spacer()
                BarcodeView(format: card.codeFormat, value: card.codeValue, quietZone: 24)
                    .frame(maxWidth: card.codeFormat.is2D ? 340 : .infinity)
                    .frame(height: card.codeFormat.is2D ? 340 : 180)
                Text(card.displayNumber)
                    .font(.system(.title, design: .monospaced).weight(.semibold))
                    .foregroundStyle(.black)
                    .minimumScaleFactor(0.5).lineLimit(1)
                    .textSelection(.enabled)
                if !card.holder.isEmpty {
                    Text(card.holder).font(.headline).foregroundStyle(.gray)
                }
                Spacer()
                Button { dismiss() } label: {
                    Label("Chiudi", systemImage: "xmark").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.black)
                .controlSize(.large)
            }
            .padding(24)
        }
        .preferredColorScheme(.light)
        .statusBarHidden()
        .gesture(DragGesture().onEnded { if $0.translation.height > 120 { dismiss() } })
        .onAppear { ScreenBrightness.boost() }
        .onDisappear { ScreenBrightness.restore() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { ScreenBrightness.boost() } else { ScreenBrightness.restore() }
        }
    }
}
