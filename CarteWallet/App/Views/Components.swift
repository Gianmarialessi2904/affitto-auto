import SwiftUI
import WalletCore

/// Codice disegnato nitido, su fondo bianco con quiet zone.
struct BarcodeView: View {
    let format: CodeFormat
    let value: String
    var quietZone: CGFloat = 16

    var body: some View {
        Group {
            if let r = try? CodeImageRenderer.render(format: format, value: value) {
                if r.format.is2D {
                    Image(uiImage: r.image).interpolation(.none).resizable().scaledToFit()
                } else {
                    Image(uiImage: r.image).interpolation(.none).resizable()
                }
            } else {
                Label("Codice non valido", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
            }
        }
        .padding(.vertical, quietZone)
        .padding(.horizontal, format.is2D ? quietZone : quietZone * 2)
        .background(Color.white)
        .accessibilityElement()
        .accessibilityLabel("Codice \(format.displayName): \(value)")
    }
}

/// Anteprima in stile pass Wallet (con logo, icona e immagine di sfondo personalizzati).
struct CardPreview: View {
    let storeName: String
    let number: String
    let holder: String
    let background: RGBColor
    let foreground: RGBColor
    let artwork: CardArtwork
    let hideStoreName: Bool
    var compact = false

    init(card: Card, compact: Bool = false) {
        storeName = card.storeName; number = card.displayNumber; holder = card.holder
        background = card.background; foreground = card.foreground
        artwork = card.artwork; hideStoreName = card.hideStoreName
        self.compact = compact
    }

    init(draft: CardDraft) {
        storeName = draft.storeName; number = draft.cardNumber.nonEmpty ?? draft.codeValue
        holder = draft.holder; background = draft.background; foreground = draft.foreground
        artwork = draft.artwork; hideStoreName = draft.hideStoreName
    }

    private var initial: String { String(storeName.trimmingCharacters(in: .whitespaces).first ?? "C").uppercased() }
    private var logoHeight: CGFloat { compact ? 28 : 36 }

    @ViewBuilder private var logo: some View {
        if let data = artwork.logoImage, let img = UIImage(data: data) {
            Image(uiImage: img).resizable().scaledToFit()
                .frame(maxWidth: logoHeight * 3.2, maxHeight: logoHeight, alignment: .leading)
        } else if let symbol = artwork.logoSymbol {
            Image(systemName: symbol).resizable().scaledToFit()
                .frame(width: logoHeight * 0.8, height: logoHeight * 0.8)
                .frame(width: logoHeight, height: logoHeight)
        } else {
            Text(initial)
                .font(.system(compact ? .subheadline : .headline, design: .rounded).bold())
                .foregroundStyle(background.color)
                .frame(width: logoHeight, height: logoHeight)
                .background(Circle().fill(foreground.color))
        }
    }

    private var numberBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("NUMERO CARTA").font(.caption2.weight(.semibold)).opacity(0.75)
            Text(number.nonEmpty ?? "—").font(compact ? .callout.monospaced() : .title3.monospaced())
                .lineLimit(1).minimumScaleFactor(0.6)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 10) {
            HStack(spacing: 10) {
                logo.accessibilityHidden(true)
                if !hideStoreName || compact {
                    Text(storeName.nonEmpty ?? "Nuova carta")
                        .font(compact ? .headline : .title3.bold())
                        .lineLimit(1)
                }
                Spacer()
            }
            if !compact, let data = artwork.stripImage, let strip = UIImage(data: data) {
                // Come in Wallet: immagine a tutta larghezza con il numero sopra.
                ZStack(alignment: .bottomLeading) {
                    Color.clear
                        .aspectRatio(375 / 123, contentMode: .fit)
                        .overlay(Image(uiImage: strip).resizable().scaledToFill())
                        .clipped()
                    numberBlock
                        .padding(10)
                        .shadow(color: .black.opacity(0.5), radius: 3)
                }
                .padding(.horizontal, -18)
            } else {
                if !compact { Spacer(minLength: 0) }
                numberBlock
            }
            if !compact, !holder.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("TITOLARE").font(.caption2.weight(.semibold)).opacity(0.75)
                    Text(holder).font(.callout)
                }
            }
        }
        .foregroundStyle(foreground.color)
        .padding(compact ? 12 : 18)
        .frame(maxWidth: .infinity, minHeight: compact ? 84 : 190, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: compact ? 12 : 18, style: .continuous).fill(background.color.gradient))
        .clipShape(RoundedRectangle(cornerRadius: compact ? 12 : 18, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Avvisi comuni (codice dinamico, conversione formato in Wallet).
struct NoticeView: View {
    let text: String
    var systemImage = "exclamationmark.triangle.fill"
    var tint: Color = .orange

    var body: some View {
        Label { Text(text).font(.footnote) } icon: { Image(systemName: systemImage).foregroundStyle(tint) }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
    }
}

enum Notices {
    static let dynamicCode = "Questo codice potrebbe essere temporaneo (alcune app lo rigenerano periodicamente). Se in cassa non viene accettato, importa uno screenshot nuovo con \"Aggiorna da nuovo screenshot\"."
}

/// Binding di comodo per alert basati su un messaggio opzionale.
extension Binding where Value == Bool {
    init(presenting message: Binding<String?>) {
        self.init(get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } })
    }
}

struct IdentifiableURL: Identifiable {
    let url: URL
    var id: URL { url }
}
