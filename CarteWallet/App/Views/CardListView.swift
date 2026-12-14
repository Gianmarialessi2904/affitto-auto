import PhotosUI
import SwiftData
import SwiftUI
import WalletCore

struct CardListView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \Card.sortIndex) private var cards: [Card]

    @State private var search = ""
    @State private var path = NavigationPath()
    @State private var quickAdd: QuickAddItem?
    @State private var importRequest: ImportRequest?
    @State private var showPhotoPicker = false
    @State private var photoItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var pendingScan: QuickAddSource?
    @State private var showSettings = false
    @State private var errorMessage: String?
    @State private var certificateProblem: String?

    private var filtered: [Card] {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return cards }
        return cards.filter {
            $0.storeName.localizedCaseInsensitiveContains(q)
                || $0.cardNumber.localizedCaseInsensitiveContains(q)
                || $0.holder.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    addButtons
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowSeparator(.hidden)
                    if let problem = certificateProblem {
                        NoticeView(text: "Pass Wallet non disponibili: \(problem)")
                            .listRowSeparator(.hidden)
                    }
                }

                if cards.isEmpty {
                    Text("Le carte create compariranno qui. Scegli lo screenshot della carta (o inquadrala con la fotocamera): l'app legge il codice, firma il pass e lo aggiunge ad Apple Wallet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .listRowSeparator(.hidden)
                } else {
                    Section("Le mie carte") {
                        ForEach(filtered) { card in
                            NavigationLink(value: card) {
                                CardPreview(card: card, compact: true)
                            }
                            .listRowSeparator(.hidden)
                        }
                        .onMove(perform: search.isEmpty ? move : nil)
                        .onDelete(perform: delete)
                    }
                }
            }
            .listStyle(.plain)
            .searchable(text: $search, prompt: "Cerca carta")
            .navigationTitle("Carte")
            .navigationDestination(for: Card.self) { CardDetailView(card: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Impostazioni")
                }
                if !cards.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) { EditButton() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Inserimento manuale", systemImage: "keyboard") { importRequest = ImportRequest() }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("Altre azioni")
                }
            }
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                do {
                    if let data = try await item.loadTransferable(type: Data.self) {
                        quickAdd = QuickAddItem(source: .image(data))
                    }
                } catch {
                    errorMessage = "Impossibile caricare l'immagine: \(error.localizedDescription)"
                }
                photoItem = nil
            }
        }
        .fullScreenCover(isPresented: $showCamera, onDismiss: {
            if let scan = pendingScan {
                pendingScan = nil
                quickAdd = QuickAddItem(source: scan)
            }
        }) {
            CameraScannerView { payload, format, photo in
                pendingScan = .scanned(payload: payload, format: format, photo: photo)
            }
        }
        .sheet(item: $quickAdd) { item in
            QuickAddView(source: item.source) { card in
                if !path.isEmpty { path.removeLast(path.count) }
                path.append(card)
            }
        }
        .sheet(item: $importRequest) { request in
            ImportFlowView(request: request) { card in path.append(card) }
        }
        .sheet(isPresented: $showSettings, onDismiss: refreshCertificateStatus) { SettingsView() }
        .alert("Errore", isPresented: Binding(presenting: $errorMessage)) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .onAppear {
            refreshCertificateStatus()
            checkInbox()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { checkInbox() }
        }
    }

    private var addButtons: some View {
        HStack(spacing: 12) {
            bigButton("Scegli screenshot", systemImage: "photo.on.rectangle", prominent: true) {
                showPhotoPicker = true
            }
            bigButton("Fotocamera", systemImage: "camera.viewfinder", prominent: false) {
                showCamera = true
            }
        }
    }

    private func bigButton(_ title: String, systemImage: String, prominent: Bool,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: systemImage).font(.system(size: 30))
                Text(title).font(.headline).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 96)
            .foregroundStyle(prominent ? Color.white : Color.accentColor)
            .background(prominent ? Color.accentColor : Color.accentColor.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    private func refreshCertificateStatus() {
        let s = CertificateStore.status()
        certificateProblem = s.isReady ? nil : s.problem
    }

    /// Immagini arrivate dalla Share Extension: stesso flusso rapido.
    private func checkInbox() {
        guard quickAdd == nil, importRequest == nil, let data = SharedInbox.popFirst() else { return }
        quickAdd = QuickAddItem(source: .image(data))
    }

    private func move(from source: IndexSet, to destination: Int) {
        var ordered = cards
        ordered.move(fromOffsets: source, toOffset: destination)
        for (i, card) in ordered.enumerated() where card.sortIndex != i { card.sortIndex = i }
        try? context.save()
    }

    private func delete(at offsets: IndexSet) {
        let list = filtered
        for i in offsets { context.delete(list[i]) }
        try? context.save()
    }
}
