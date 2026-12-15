import SwiftData
import SwiftUI
import WalletCore

/// Flusso di import: analisi screenshot → scelta del codice → conferma dati → salvataggio.
struct ImportFlowView: View {
    let request: ImportRequest
    var onSaved: ((Card) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \Card.sortIndex) private var cards: [Card]

    private enum Phase { case analyzing, choose, noCode, edit }

    @State private var phase: Phase = .analyzing
    @State private var draft = CardDraft()
    @State private var image: UIImage?
    @State private var codes: [DetectedCode] = []
    @State private var suggestions: CardSuggestions?

    private var isUpdate: Bool { request.existingCard != nil }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(isUpdate ? "Aggiorna carta" : "Nuova carta")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                    if phase == .edit {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Salva", action: save).disabled(!draft.isValid)
                        }
                    }
                }
        }
        .interactiveDismissDisabled(phase == .edit)
        .task { await analyze() }
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .analyzing:
            VStack(spacing: 16) {
                ProgressView()
                Text("Cerco QR e codici a barre…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .choose:
            List {
                Section {
                    ForEach(codes) { code in
                        Button { use(code) } label: { codeRow(code) }
                            .buttonStyle(.plain)
                    }
                } header: {
                    Text("Ho trovato \(codes.count) codici")
                } footer: {
                    Text("Scegli quello della carta fedeltà.")
                }
            }

        case .noCode:
            ContentUnavailableView {
                Label("Nessun codice trovato", systemImage: "barcode.viewfinder")
            } description: {
                Text("Nello screenshot non ho trovato QR o codici a barre leggibili. Prova con un'immagine in cui il codice è intero e nitido, oppure inserisci il numero a mano.")
            } actions: {
                Button("Inserisci a mano") {
                    if draft.codeValue.isEmpty, let n = suggestions?.cardNumber { draft.codeValue = n; draft.codeFormat = .code128 }
                    phase = .edit
                }
                .buttonStyle(.borderedProminent)
            }

        case .edit:
            CardEditorForm(draft: $draft, screenshot: image)
        }
    }

    private func codeRow(_ code: DetectedCode) -> some View {
        HStack(spacing: 12) {
            if let img = image, let crop = img.crop(visionRect: code.boundingBox) {
                Image(uiImage: crop).resizable().scaledToFit()
                    .frame(width: 72, height: 72)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(code.format.displayName).font(.headline)
                Text(code.payload).font(.callout.monospaced()).lineLimit(2).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }

    // MARK: Logica

    private func analyze() async {
        guard phase == .analyzing else { return }
        if let existing = request.existingCard { draft = CardDraft(card: existing) }

        guard let data = request.imageData else { phase = .edit; return }
        guard let img = UIImage(data: data) else { phase = .noCode; return }
        image = img
        draft.screenshot = data

        async let found = try? BarcodeScannerService.detectCodes(in: img)
        async let lines = BarcodeScannerService.recognizeText(in: img)
        let (detected, text) = await (found ?? [], lines)
        codes = detected
        let s = CardTextHeuristics.suggestions(from: text, codePayload: detected.first?.payload)
        suggestions = s

        if !isUpdate {
            if let name = s.storeName { draft.storeName = name }
            if let holder = s.holder { draft.holder = holder }
            if let hex = s.colorHex, let c = RGBColor(hex: hex) {
                draft.background = c
                draft.foreground = c.contrastingText
            }
            // Numero "in chiaro" se diverso dal contenuto del codice (es. Despar: numero ≠ QR).
            if let n = s.cardNumber { draft.cardNumber = n }
        }
        draft.looksDynamic = s.looksDynamic

        switch detected.count {
        case 0: phase = .noCode
        case 1: use(detected[0])
        default: phase = .choose
        }
    }

    private func use(_ code: DetectedCode) {
        draft.codeFormat = code.format
        draft.codeValue = code.payload
        if CardTextHeuristics.looksLikeToken(code.payload) { draft.looksDynamic = true }
        if draft.cardNumber == code.payload { draft.cardNumber = "" }
        phase = .edit
    }

    private func save() {
        if let existing = request.existingCard {
            existing.apply(draft)
            try? context.save()
            dismiss()
            onSaved?(existing)
            return
        }
        let card = Card(storeName: draft.storeName, cardNumber: draft.cardNumber, codeFormat: draft.codeFormat,
                        codeValue: draft.codeValue, backgroundHex: draft.background.hex,
                        foregroundHex: draft.foreground.hex,
                        sortIndex: (cards.map(\.sortIndex).max() ?? -1) + 1)
        card.apply(draft)
        context.insert(card)
        try? context.save()
        dismiss()
        onSaved?(card)
    }
}

/// Form di modifica dei dati della carta (condiviso tra import e modifica).
struct CardEditorForm: View {
    @Binding var draft: CardDraft
    var screenshot: UIImage?

    private var formats: [CodeFormat] {
        CodeFormat.manualChoices.contains(draft.codeFormat)
            ? CodeFormat.manualChoices : [draft.codeFormat] + CodeFormat.manualChoices
    }

    private let palette = ["#1E7B34", "#00843D", "#E30613", "#004E9F", "#0050AA", "#F39200", "#6E2C8C", "#1C1C1E", "#FFFFFF"]

    var body: some View {
        Form {
            Section {
                CardPreview(draft: draft)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }

            if draft.looksDynamic {
                Section { NoticeView(text: Notices.dynamicCode) }
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }

            Section("Carta") {
                TextField("Nome negozio", text: $draft.storeName)
                    .textInputAutocapitalization(.words)
                TextField("Titolare (facoltativo)", text: $draft.holder)
                    .textInputAutocapitalization(.words)
                    .textContentType(.name)
                TextField("Numero carta mostrato", text: $draft.cardNumber)
                    .keyboardType(.numbersAndPunctuation)
                    .font(.body.monospaced())
            }

            Section {
                Picker("Formato", selection: $draft.codeFormat) {
                    ForEach(formats) { Text($0.displayName).tag($0) }
                }
                TextField("Contenuto del codice", text: $draft.codeValue, axis: .vertical)
                    .font(.body.monospaced())
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                if let err = draft.codeError {
                    Label(err, systemImage: "xmark.octagon").foregroundStyle(.red).font(.footnote)
                } else {
                    BarcodeView(format: draft.codeFormat, value: draft.codeValue)
                        .frame(height: draft.codeFormat.is2D ? 180 : 110)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            } header: {
                Text("Codice")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Il contenuto è quello letto dallo scanner in cassa: verifica che sia identico all'originale.")
                    if let note = draft.codeFormat.walletConversionNote { Text(note) }
                }
            }

            Section("Colori") {
                ColorPicker("Sfondo", selection: Binding(
                    get: { draft.background.color },
                    set: { draft.background = RGBColor($0) }), supportsOpacity: false)
                ColorPicker("Testo", selection: Binding(
                    get: { draft.foreground.color },
                    set: { draft.foreground = RGBColor($0) }), supportsOpacity: false)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(palette, id: \.self) { hex in
                            let c = RGBColor(hex: hex)!
                            Button {
                                draft.background = c
                                draft.foreground = c.contrastingText
                            } label: {
                                Circle().fill(c.color)
                                    .overlay(Circle().stroke(Color.secondary.opacity(0.4), lineWidth: 1))
                                    .frame(width: 30, height: 30)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Colore \(hex)")
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            CustomizationSection(draft: $draft)

            Section("Note") {
                TextField("Note (facoltative)", text: $draft.notes, axis: .vertical)
            }

            if let screenshot {
                Section("Screenshot originale") {
                    Image(uiImage: screenshot).resizable().scaledToFit()
                        .frame(maxHeight: 260)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel("Screenshot importato")
                }
            }
        }
    }
}

/// Modifica di una carta esistente.
struct CardEditSheet: View {
    let card: Card
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var draft = CardDraft()
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            CardEditorForm(draft: $draft, screenshot: card.screenshot.flatMap(UIImage.init(data:)))
                .navigationTitle("Modifica carta")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Salva") {
                            card.apply(draft)
                            try? context.save()
                            dismiss()
                        }
                        .disabled(!draft.isValid)
                    }
                }
        }
        .onAppear {
            if !loaded { draft = CardDraft(card: card); loaded = true }
        }
    }
}
