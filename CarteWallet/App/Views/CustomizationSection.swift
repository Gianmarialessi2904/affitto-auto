import PhotosUI
import SwiftUI
import WalletCore

/// Personalizzazione della carta: logo (iniziale, icona o foto) e immagine di sfondo.
/// Vale sia per l'anteprima in app sia per il pass Apple Wallet.
struct CustomizationSection: View {
    @Binding var draft: CardDraft

    @State private var kind: CardArtwork.LogoKind = .initial
    @State private var loaded = false
    @State private var logoItem: PhotosPickerItem?
    @State private var stripItem: PhotosPickerItem?
    @State private var showLogoPicker = false
    @State private var showStripPicker = false

    static let symbols = [
        "cart.fill", "basket.fill", "bag.fill", "storefront.fill", "fork.knife", "cup.and.saucer.fill",
        "wineglass.fill", "fuelpump.fill", "cross.case.fill", "pills.fill", "tshirt.fill", "gift.fill",
        "book.fill", "film.fill", "gamecontroller.fill", "music.note", "camera.fill", "airplane",
        "car.fill", "tram.fill", "bicycle", "figure.run", "dumbbell.fill", "pawprint.fill",
        "leaf.fill", "hammer.fill", "wrench.and.screwdriver.fill", "house.fill", "scissors", "paintbrush.fill",
        "creditcard.fill", "tag.fill", "percent", "star.fill", "heart.fill", "sparkles",
    ]

    var body: some View {
        Section {
            Picker("Logo", selection: $kind) {
                ForEach(CardArtwork.LogoKind.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .onChange(of: kind) { _, new in setKind(new) }
            .onChange(of: draft.artwork) { _, a in
                // La bozza può essere caricata dopo la comparsa della sezione.
                if a.logoKind != .initial, a.logoKind != kind { kind = a.logoKind }
            }
            .photosPicker(isPresented: $showLogoPicker, selection: $logoItem, matching: .images)
            .onChange(of: logoItem) { _, item in load(item, logo: true) }

            switch kind {
            case .initial:
                Text("In alto a sinistra viene mostrata l'iniziale del negozio.")
                    .font(.footnote).foregroundStyle(.secondary)
            case .symbol:
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 46), spacing: 8)], spacing: 8) {
                    ForEach(Self.symbols, id: \.self) { name in
                        let selected = draft.artwork.logoSymbol == name
                        Button { draft.artwork.logoSymbol = name } label: {
                            Image(systemName: name)
                                .font(.title3)
                                .frame(width: 46, height: 46)
                                .foregroundStyle(selected ? Color.white : Color.primary)
                                .background(selected ? Color.accentColor : Color.secondary.opacity(0.1),
                                            in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(name)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
            case .photo:
                Button {
                    showLogoPicker = true
                } label: {
                    Label(draft.artwork.logoImage == nil ? "Scegli il logo dalle foto" : "Cambia logo",
                          systemImage: "photo")
                }
                if let data = draft.artwork.logoImage {
                    Button("Usa il colore del logo come sfondo", systemImage: "eyedropper") {
                        if let c = ImageTools.averageColor(of: data) {
                            draft.background = c
                            draft.foreground = c.contrastingText
                        }
                    }
                }
            }

            Toggle("Mostra il nome accanto al logo", isOn: Binding(
                get: { !draft.hideStoreName }, set: { draft.hideStoreName = !$0 }))
        } header: {
            Text("Logo")
        } footer: {
            Text("Per il logo rende meglio un'immagine con sfondo trasparente (PNG). Se il logo contiene già il nome del negozio, disattiva \"Mostra il nome\".")
        }

        Section {
            if let data = draft.artwork.stripImage, let img = UIImage(data: data) {
                Image(uiImage: img).resizable().scaledToFill()
                    .frame(height: 90).frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .accessibilityLabel("Immagine della carta")
            }
            Button {
                showStripPicker = true
            } label: {
                Label(draft.artwork.stripImage == nil ? "Aggiungi immagine dalle foto" : "Cambia immagine",
                      systemImage: "photo.on.rectangle")
            }
            .photosPicker(isPresented: $showStripPicker, selection: $stripItem, matching: .images)
            .onChange(of: stripItem) { _, item in load(item, logo: false) }
            if draft.artwork.stripImage != nil {
                Button("Rimuovi immagine", systemImage: "trash", role: .destructive) {
                    draft.artwork.stripImage = nil
                }
            }
        } header: {
            Text("Immagine della carta")
        } footer: {
            Text("Compare a tutta larghezza dietro al numero, come sulle carte vere. Va bene una foto orizzontale (circa 3:1).")
        }
        .onAppear {
            if !loaded { kind = draft.artwork.logoKind; loaded = true }
        }
    }

    private func setKind(_ k: CardArtwork.LogoKind) {
        switch k {
        case .initial:
            draft.artwork.logoImage = nil
            draft.artwork.logoSymbol = nil
        case .symbol:
            draft.artwork.logoImage = nil
            if draft.artwork.logoSymbol == nil { draft.artwork.logoSymbol = Self.symbols[0] }
        case .photo:
            draft.artwork.logoSymbol = nil
            if draft.artwork.logoImage == nil && loaded { showLogoPicker = true }
        }
    }

    private func load(_ item: PhotosPickerItem?, logo: Bool) {
        guard let item else { return }
        Task {
            if let data = try? await item.loadTransferable(type: Data.self) {
                if logo {
                    draft.artwork.logoImage = ImageTools.preparedLogo(from: data)
                    draft.artwork.logoSymbol = nil
                } else {
                    draft.artwork.stripImage = ImageTools.preparedStrip(from: data)
                }
            }
            if logo { logoItem = nil } else { stripItem = nil }
        }
    }
}
