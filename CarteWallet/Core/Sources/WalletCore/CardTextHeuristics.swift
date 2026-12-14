import Foundation

/// Suggerimenti ricavati dal testo OCR dello screenshot. L'utente conferma sempre.
public struct CardSuggestions: Equatable, Sendable {
    public var storeName: String?
    public var cardNumber: String?
    public var holder: String?
    public var colorHex: String?
    public var looksDynamic: Bool
}

public enum CardTextHeuristics {
    /// Insegne comuni in Italia → colore tipico (indicativo).
    public static let knownStores: [(match: String, name: String, color: String)] = [
        ("eurospar", "Eurospar", "#1E7B34"), ("interspar", "Interspar", "#1E7B34"),
        ("despar", "Despar", "#1E7B34"), ("fidaty", "Esselunga Fidaty", "#00843D"),
        ("esselunga", "Esselunga", "#00843D"), ("coop", "Coop", "#E30613"),
        ("conad", "Conad", "#E30613"), ("carrefour", "Carrefour", "#004E9F"),
        ("lidl", "Lidl", "#0050AA"), ("eurospin", "Eurospin", "#004B93"),
        ("bennet", "Bennet", "#E2001A"), ("tigros", "Tigros", "#E30613"),
        ("pam", "Pam", "#E2001A"), ("penny", "Penny", "#CD1719"),
        ("iper", "Iper", "#E30613"), ("famila", "Famila", "#E2001A"),
        ("crai", "Crai", "#E30613"), ("sigma", "Sigma", "#E30613"),
        ("decathlon", "Decathlon", "#0082C3"), ("ikea", "IKEA Family", "#0058A3"),
        ("mediaworld", "MediaWorld", "#DF0000"), ("unieuro", "Unieuro", "#E2001A"),
        ("feltrinelli", "laFeltrinelli", "#E30613"), ("douglas", "Douglas", "#000000"),
        ("sephora", "Sephora", "#000000"), ("tigotà", "Tigotà", "#E4007C"),
        ("acqua & sapone", "Acqua & Sapone", "#00A0E3"), ("md", "MD", "#E30613"),
    ]

    private static let dynamicHints = [
        "valido per", "scade tra", "si aggiorna", "aggiornato", "secondi", "codice temporaneo",
        "monouso", "una sola volta", "valid for", "expires", "refresh",
    ]

    public static func suggestions(from lines: [String], codePayload: String?) -> CardSuggestions {
        let text = lines.joined(separator: "\n").lowercased()
        var store: (name: String, color: String)?
        for s in knownStores {
            // parola intera per i nomi corti (es. "md", "pam")
            let hit = s.match.count <= 3
                ? text.range(of: "\\b\(NSRegularExpression.escapedPattern(for: s.match))\\b", options: .regularExpression) != nil
                : text.contains(s.match)
            if hit { store = (s.name, s.color); break }
        }

        // Numero carta: sequenze di 6-20 cifre (anche con spazi), preferendo quelle diverse dal payload.
        var candidates: [String] = []
        for line in lines {
            let compact = line.replacingOccurrences(of: " ", with: "")
            if let r = compact.range(of: "[0-9]{6,20}", options: .regularExpression) {
                candidates.append(String(compact[r]))
            }
        }
        let number = candidates.first(where: { $0 != codePayload }) ?? candidates.first

        // Titolare: riga dopo "titolare"/"intestatario", se presente.
        var holder: String?
        for (i, line) in lines.enumerated() {
            let l = line.lowercased()
            for key in ["titolare", "intestatario", "intestata a", "nome"] where l.contains(key) {
                let rest = line[line.range(of: key, options: .caseInsensitive)!.upperBound...]
                    .trimmingCharacters(in: CharacterSet(charactersIn: ": ").union(.whitespaces))
                if !rest.isEmpty { holder = rest } else if i + 1 < lines.count { holder = lines[i + 1] }
                break
            }
            if holder != nil { break }
        }

        let dynamicText = dynamicHints.contains { text.contains($0) }
        return CardSuggestions(storeName: store?.name, cardNumber: number, holder: holder,
                               colorHex: store?.color,
                               looksDynamic: dynamicText || looksLikeToken(codePayload))
    }

    /// Payload che sembrano token temporanei (JWT, base64 lunghi, timestamp).
    public static func looksLikeToken(_ payload: String?) -> Bool {
        guard let p = payload else { return false }
        if p.split(separator: ".").count == 3, p.count > 40 { return true } // JWT
        if p.count > 60, p.range(of: "^[A-Za-z0-9+/=_-]+$", options: .regularExpression) != nil { return true }
        if p.range(of: "1[6-9][0-9]{8}", options: .regularExpression) != nil, p.count > 20 { return true } // epoch
        return false
    }
}
