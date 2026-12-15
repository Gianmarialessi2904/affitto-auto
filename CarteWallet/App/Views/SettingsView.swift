import SwiftData
import SwiftUI
import UniformTypeIdentifiers
import WalletCore

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \Card.sortIndex) private var cards: [Card]

    @AppStorage(AppConfig.passTypeIDKey) private var passTypeID = ""
    @AppStorage(AppConfig.teamIDKey) private var teamID = ""
    @AppStorage(AppConfig.includeScreenshotsInBackupKey) private var includeScreenshots = true

    @State private var status = CertificateStore.status()
    @State private var importer: ImporterMode?
    @State private var pendingP12: Data?
    @State private var p12Password = ""
    @State private var askPassword = false
    @State private var message: String?
    @State private var shareURL: IdentifiableURL?
    @State private var confirmRemove = false

    private enum ImporterMode: Identifiable {
        case certificates, backup
        var id: Self { self }
    }

    var body: some View {
        NavigationStack {
            Form {
                certificateSection
                identifiersSection
                backupSection
                Section("Privacy") {
                    Text("Carte, certificati e chiavi restano solo su questo iPhone. L'app non usa la rete, non ha account e non invia dati: la firma dei pass avviene sul dispositivo.")
                        .font(.footnote)
                }
            }
            .navigationTitle("Impostazioni")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fine") { dismiss() } } }
            .fileImporter(isPresented: Binding(get: { importer != nil }, set: { if !$0 { importer = nil } }),
                          allowedContentTypes: importer == .backup ? [.json] : [.item],
                          allowsMultipleSelection: importer == .certificates) { result in
                let mode = importer
                importer = nil
                switch result {
                case .success(let urls):
                    if mode == .backup { importBackup(urls.first) } else { importCertificateFiles(urls) }
                case .failure(let error):
                    message = error.localizedDescription
                }
            }
            .alert("Password del file .p12", isPresented: $askPassword) {
                SecureField("Password", text: $p12Password)
                Button("Importa", action: importPendingP12)
                Button("Annulla", role: .cancel) { pendingP12 = nil; p12Password = "" }
            } message: {
                Text("La password scelta quando hai esportato il certificato. Viene salvata nel Portachiavi.")
            }
            .alert("Impostazioni", isPresented: Binding(presenting: $message)) {
                Button("OK", role: .cancel) {}
            } message: { Text(message ?? "") }
            .confirmationDialog("Rimuovere certificato, chiave e WWDR da questo iPhone?", isPresented: $confirmRemove,
                                titleVisibility: .visible) {
                Button("Rimuovi", role: .destructive) {
                    CertificateStore.removeAll()
                    status = CertificateStore.status()
                }
            }
            .sheet(item: $shareURL) { ShareSheet(items: [$0.url]) }
        }
    }

    // MARK: Sezioni

    private var certificateSection: some View {
        Section {
            if let c = status.certificate {
                LabeledContent("Pass Type ID", value: c.passTypeIdentifier ?? "—")
                LabeledContent("Team ID", value: c.teamIdentifier ?? "—")
                if let exp = c.notAfter {
                    LabeledContent("Scadenza", value: exp.formatted(date: .abbreviated, time: .omitted))
                        .foregroundStyle(c.isExpired() ? Color.red : Color.primary)
                }
                if let source = status.source { LabeledContent("Origine", value: source) }
            }
            if status.isReady {
                Label("Pronto per firmare i pass", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
            } else if let p = status.problem {
                Label(p, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.footnote)
            }
            Button("Importa file certificato…", systemImage: "square.and.arrow.down") { importer = .certificates }
            Button("Rimuovi certificati", systemImage: "trash", role: .destructive) { confirmRemove = true }
        } header: {
            Text("Certificato Pass Type ID")
        } footer: {
            Text("Seleziona insieme i file necessari: il .p12 (certificato + chiave), oppure il .cer scaricato da Apple con la chiave .pem della CSR; in entrambi i casi aggiungi il certificato intermedio Apple WWDR (AppleWWDRCAG4.cer). L'app riconosce da sola ogni file.")
        }
    }

    private var identifiersSection: some View {
        Section {
            TextField("Pass Type ID", text: $passTypeID,
                      prompt: Text(AppConfig.defaultPassTypeID.nonEmpty ?? "pass.com.esempio.carte"))
                .autocorrectionDisabled().textInputAutocapitalization(.never)
            TextField("Team ID", text: $teamID, prompt: Text(AppConfig.defaultTeamID.nonEmpty ?? "ABCDE12345"))
                .autocorrectionDisabled().textInputAutocapitalization(.characters)
        } header: {
            Text("Identificativi")
        } footer: {
            Text("Di norma vengono letti dal certificato (campi UID e OU) e questi valori sono usati solo se il certificato non li contiene. Devono coincidere con quelli registrati su developer.apple.com.")
        }
    }

    private var backupSection: some View {
        Section {
            Toggle("Includi gli screenshot", isOn: $includeScreenshots)
            Button("Esporta libreria (JSON)", systemImage: "square.and.arrow.up", action: exportBackup)
                .disabled(cards.isEmpty)
            Button("Importa backup…", systemImage: "square.and.arrow.down") { importer = .backup }
        } header: {
            Text("Backup (\(cards.count) carte)")
        } footer: {
            Text("Il backup contiene i numeri delle tue carte: conservalo in un posto sicuro. I certificati non vengono inclusi.")
        }
    }

    // MARK: Azioni

    private func readSecurityScoped(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try Data(contentsOf: url)
    }

    private func importCertificateFiles(_ urls: [URL]) {
        var done: [String] = []
        var errors: [String] = []
        for url in urls {
            do {
                let data = try readSecurityScoped(url)
                let ext = url.pathExtension.lowercased()
                if ext == "p12" || ext == "pfx" {
                    pendingP12 = data
                    continue
                }
                switch try CertificateStore.importCertificateOrKey(data) {
                case .signerCertificate: done.append("Certificato Pass Type ID importato.")
                case .wwdr: done.append("Certificato intermedio WWDR importato.")
                case .privateKey: done.append("Chiave privata importata.")
                case .p12: break
                }
            } catch {
                errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        status = CertificateStore.status()
        if pendingP12 != nil {
            // Attende la chiusura del selettore file prima di mostrare l'alert.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { askPassword = true }
        }
        let text = (done + errors).joined(separator: "\n")
        if !text.isEmpty, pendingP12 == nil { message = text + statusSuffix }
    }

    private var statusSuffix: String {
        status.isReady ? "\n\nTutto pronto: ora puoi aggiungere le carte ad Apple Wallet." : ""
    }

    private func importPendingP12() {
        guard let data = pendingP12 else { return }
        do {
            try CertificateStore.importP12(data, password: p12Password)
            status = CertificateStore.status()
            message = "Certificato .p12 importato." + (status.isReady ? statusSuffix : "\n\n" + (status.problem ?? ""))
        } catch {
            message = error.localizedDescription
        }
        pendingP12 = nil
        p12Password = ""
    }

    private func exportBackup() {
        do {
            let records = cards.map { card -> LibraryBackup.Card in
                var r = card.backupRecord
                if !includeScreenshots { r.screenshot = nil }
                return r
            }
            let data = try LibraryBackup(cards: records).encoded()
            let day = Date().formatted(.iso8601.year().month().day())
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("carte-backup-\(day).json")
            try data.write(to: url, options: .atomic)
            shareURL = IdentifiableURL(url: url)
        } catch {
            message = "Esportazione non riuscita: \(error.localizedDescription)"
        }
    }

    private func importBackup(_ url: URL?) {
        guard let url else { return }
        do {
            let backup = try LibraryBackup.decode(try readSecurityScoped(url))
            var added = 0, updated = 0
            let existing = Dictionary(uniqueKeysWithValues: cards.map { ($0.id, $0) })
            var nextIndex = (cards.map(\.sortIndex).max() ?? -1) + 1
            for record in backup.cards {
                if let card = existing[record.id] {
                    card.storeName = record.storeName
                    card.holder = record.holder
                    card.cardNumber = record.cardNumber
                    card.codeFormat = record.codeFormat
                    card.codeValue = record.codeValue
                    card.backgroundHex = record.backgroundHex
                    card.foregroundHex = record.foregroundHex
                    card.notes = record.notes
                    if let s = record.screenshot { card.screenshot = s }
                    card.applyCustomization(from: record)
                    card.updatedAt = Date()
                    updated += 1
                } else {
                    let card = Card(backup: record)
                    card.sortIndex = nextIndex
                    nextIndex += 1
                    context.insert(card)
                    added += 1
                }
            }
            try context.save()
            message = "Backup importato: \(added) carte aggiunte, \(updated) aggiornate."
        } catch {
            message = "Importazione non riuscita: \(error.localizedDescription)"
        }
    }
}
