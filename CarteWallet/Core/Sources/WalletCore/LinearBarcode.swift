import Foundation

/// Encoder per i codici lineari che CoreImage non sa generare (EAN/UPC, Code 39, ITF).
/// Restituiscono i moduli (true = barra) senza quiet zone.
public enum LinearBarcode {
    public enum EncodeError: Error, LocalizedError, Equatable {
        case invalidLength(expected: String)
        case invalidCharacters
        case wrongCheckDigit(expected: Int)

        public var errorDescription: String? {
            switch self {
            case .invalidLength(let e): return "Lunghezza non valida: servono \(e) cifre."
            case .invalidCharacters: return "Il valore contiene caratteri non ammessi per questo formato."
            case .wrongCheckDigit(let d): return "La cifra di controllo non torna (dovrebbe essere \(d))."
            }
        }
    }

    // MARK: EAN / UPC

    private static let lCodes = ["0001101", "0011001", "0010011", "0111101", "0100011",
                                 "0110001", "0101111", "0111011", "0110111", "0001011"]
    private static let parity = ["LLLLLL", "LLGLGG", "LLGGLG", "LLGGGL", "LGLLGG",
                                 "LGGLLG", "LGGGLL", "LGLGLG", "LGLGGL", "LGGLGL"]

    private static func rCode(_ d: Int) -> String { String(lCodes[d].map { $0 == "0" ? "1" : "0" }) }
    private static func gCode(_ d: Int) -> String { String(rCode(d).reversed()) }
    private static func bits(_ s: String) -> [Bool] { s.map { $0 == "1" } }

    private static func digits(_ s: String) throws -> [Int] {
        let d = s.compactMap { $0.wholeNumberValue }
        guard d.count == s.count, s.allSatisfy({ $0.isASCII }) else { throw EncodeError.invalidCharacters }
        return d
    }

    /// Cifra di controllo GTIN (EAN-8/12/13): pesi 3,1,3,1… partendo da destra.
    public static func gtinCheckDigit(_ body: [Int]) -> Int {
        var sum = 0
        for (i, d) in body.reversed().enumerated() { sum += d * (i % 2 == 0 ? 3 : 1) }
        return (10 - sum % 10) % 10
    }

    /// Normalizza un valore GTIN: aggiunge la cifra di controllo se manca, la verifica se c'è.
    public static func normalizeGTIN(_ value: String, length: Int) throws -> String {
        var d = try digits(value)
        if d.count == length - 1 { d.append(gtinCheckDigit(d)) }
        guard d.count == length else { throw EncodeError.invalidLength(expected: "\(length - 1) o \(length)") }
        let expected = gtinCheckDigit(Array(d.dropLast()))
        guard d.last == expected else { throw EncodeError.wrongCheckDigit(expected: expected) }
        return d.map(String.init).joined()
    }

    public static func ean13(_ value: String) throws -> [Bool] {
        let d = try digits(try normalizeGTIN(value, length: 13))
        var s = "101"
        let p = parity[d[0]]
        for (i, ch) in p.enumerated() { s += ch == "L" ? lCodes[d[i + 1]] : gCode(d[i + 1]) }
        s += "01010"
        for i in 7..<13 { s += rCode(d[i]) }
        s += "101"
        return bits(s)
    }

    public static func upcA(_ value: String) throws -> [Bool] {
        let n = try normalizeGTIN(value, length: 12)
        return try ean13("0" + n)
    }

    public static func ean8(_ value: String) throws -> [Bool] {
        let d = try digits(try normalizeGTIN(value, length: 8))
        var s = "101"
        for i in 0..<4 { s += lCodes[d[i]] }
        s += "01010"
        for i in 4..<8 { s += rCode(d[i]) }
        s += "101"
        return bits(s)
    }

    // MARK: Code 39

    private static let code39: [Character: String] = [
        "0": "nnnwwnwnn", "1": "wnnwnnnnw", "2": "nnwwnnnnw", "3": "wnwwnnnnn", "4": "nnnwwnnnw",
        "5": "wnnwwnnnn", "6": "nnwwwnnnn", "7": "nnnwnnwnw", "8": "wnnwnnwnn", "9": "nnwwnnwnn",
        "A": "wnnnnwnnw", "B": "nnwnnwnnw", "C": "wnwnnwnnn", "D": "nnnnwwnnw", "E": "wnnnwwnnn",
        "F": "nnwnwwnnn", "G": "nnnnnwwnw", "H": "wnnnnwwnn", "I": "nnwnnwwnn", "J": "nnnnwwwnn",
        "K": "wnnnnnnww", "L": "nnwnnnnww", "M": "wnwnnnnwn", "N": "nnnnwnnww", "O": "wnnnwnnwn",
        "P": "nnwnwnnwn", "Q": "nnnnnnwww", "R": "wnnnnnwwn", "S": "nnwnnnwwn", "T": "nnnnwnwwn",
        "U": "wwnnnnnnw", "V": "nwwnnnnnw", "W": "wwwnnnnnn", "X": "nwnnwnnnw", "Y": "wwnnwnnnn",
        "Z": "nwwnwnnnn", "-": "nwnnnnwnw", ".": "wwnnnnwnn", " ": "nwwnnnwnn", "$": "nwnwnwnnn",
        "/": "nwnwnnnwn", "+": "nwnnnwnwn", "%": "nnnwnwnwn", "*": "nwnnwnwnn",
    ]

    /// Elementi alternati barra/spazio, larghezza stretta = 1 modulo, larga = 3.
    private static func modules(_ pattern: String, startWithBar: Bool = true) -> [Bool] {
        var out: [Bool] = []
        var bar = startWithBar
        for e in pattern {
            out += Array(repeating: bar, count: e == "w" ? 3 : 1)
            bar.toggle()
        }
        return out
    }

    public static func code39(_ value: String) throws -> [Bool] {
        let v = value.uppercased()
        guard !v.isEmpty, !v.contains("*"), v.allSatisfy({ code39[$0] != nil }) else { throw EncodeError.invalidCharacters }
        var out: [Bool] = []
        for (i, ch) in ("*" + v + "*").enumerated() {
            if i > 0 { out.append(false) } // spazio tra caratteri
            out += modules(code39[ch]!)
        }
        return out
    }

    // MARK: ITF (Interleaved 2 of 5)

    private static let itfPatterns = ["nnwwn", "wnnnw", "nwnnw", "wwnnn", "nnwnw",
                                      "wnwnn", "nwwnn", "nnnww", "wnnwn", "nwnwn"]

    public static func itf(_ value: String) throws -> [Bool] {
        var d = try digits(value)
        guard !d.isEmpty else { throw EncodeError.invalidLength(expected: "almeno 2") }
        if d.count % 2 == 1 { d.insert(0, at: 0) }
        var out = modules("nnnn")
        for i in stride(from: 0, to: d.count, by: 2) {
            let bars = Array(itfPatterns[d[i]]), spaces = Array(itfPatterns[d[i + 1]])
            var interleaved = ""
            for k in 0..<5 { interleaved.append(bars[k]); interleaved.append(spaces[k]) }
            out += modules(interleaved)
        }
        out += modules("wnn")
        return out
    }

    /// Moduli per i formati gestiti qui; nil per quelli disegnati da CoreImage.
    public static func modules(for format: CodeFormat, value: String) throws -> [Bool]? {
        switch format {
        case .ean13: return try ean13(value)
        case .ean8: return try ean8(value)
        case .upca: return try upcA(value)
        case .code39: return try code39(value)
        case .itf: return try itf(value)
        default: return nil
        }
    }
}
