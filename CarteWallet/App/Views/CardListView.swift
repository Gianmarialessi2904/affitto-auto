import PhotosUI
import SwiftData
import SwiftUI

struct CardListView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \Card.sortIndex) private var cards: [Card]

    @State private var search = ""
    @State private var path = NavigationPath()
    @State private var importRequest: ImportRequest?
    @State private var showPhotoPicker = false
    @State private var photoItem: PhotosPickerItem?
    @State private var showSettings = false
    @State private var errorMessage: String?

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
            Group {
                if cards.isEmpty {
                    ContentUnavailableView {
                        Label("Nessuna carta", systemImage: "wallet.pass")
                    } description: {
                        Text("Importa lo screenshot di una carta fedeltà: l'app trova il QR o il codice a barre e la salva qui, pronta per Apple Wallet.")
                    } actions: {
                        Button("Importa screenshot") { showPhotoPicker = true }
                            .buttonStyle(.borderedProminent)
                        Button("Inserisci a mano") { importRequest = ImportRequest() }
                    }
                } else {
                    List {
                        ForEach(filtered) { card in
                            NavigationLink(value: card) {
                                CardPreview(card: card, compact: true)
                            }
                            .listRowSeparator(.hidden)
                        }
                        .onMove(perform: search.isEmpty ? move : nil)
                        .onDelete(perform: delete)
                    }
                    .listStyle(.plain)
                    .searchable(text: $search, prompt: "Cerca carta")
                }
            }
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
                        Button("Da screenshot", systemImage: "photo") { showPhotoPicker = true }
                        Button("Inserimento manuale", systemImage: "keyboard") { importRequest = ImportRequest() }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Aggiungi carta")
                }
            }
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                do {
                    if let data = try await item.loadTransferable(type: Data.self) {
                        importRequest = ImportRequest(imageData: data)
                    }
                } catch {
                    errorMessage = "Impossibile caricare l'immagine: \(error.localizedDescription)"
                }
                photoItem = nil
            }
        }
        .sheet(item: $importRequest) { request in
            ImportFlowView(request: request) { card in
                path.append(card)
            }
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .alert("Errore", isPresented: Binding(presenting: $errorMessage)) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .onAppear(perform: checkInbox)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { checkInbox() }
        }
    }

    /// Immagini arrivate dalla Share Extension.
    private func checkInbox() {
        guard importRequest == nil, let data = SharedInbox.popFirst() else { return }
        importRequest = ImportRequest(imageData: data)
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
