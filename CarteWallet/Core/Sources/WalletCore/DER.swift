import Foundation

/// Encoder/decoder DER minimale: quanto basta per leggere certificati X.509,
/// chiavi PKCS#1/PKCS#8 e scrivere una struttura CMS SignedData.
public enum DER {
    // MARK: Tag
    public static let boolean: UInt8 = 0x01
    public static let integer: UInt8 = 0x02
    public static let bitString: UInt8 = 0x03
    public static let octetString: UInt8 = 0x04
    public static let null: UInt8 = 0x05
    public static let objectIdentifier: UInt8 = 0x06
    public static let utf8String: UInt8 = 0x0C
    public static let printableString: UInt8 = 0x13
    public static let ia5String: UInt8 = 0x16
    public static let utcTime: UInt8 = 0x17
    public static let generalizedTime: UInt8 = 0x18
    public static let sequence: UInt8 = 0x30
    public static let set: UInt8 = 0x31

    public static func contextSpecific(_ n: UInt8, constructed: Bool = true) -> UInt8 {
        0x80 | (constructed ? 0x20 : 0) | n
    }

    // MARK: Encoding

    public static func length(_ n: Int) -> [UInt8] {
        if n < 0x80 { return [UInt8(n)] }
        var bytes: [UInt8] = []
        var v = n
        while v > 0 { bytes.insert(UInt8(v & 0xFF), at: 0); v >>= 8 }
        return [0x80 | UInt8(bytes.count)] + bytes
    }

    public static func tlv(_ tag: UInt8, _ content: [UInt8]) -> [UInt8] {
        [tag] + length(content.count) + content
    }

    public static func sequence(_ items: [[UInt8]]) -> [UInt8] {
        tlv(sequence, items.flatMap { $0 })
    }

    /// SET OF in DER: gli elementi vanno ordinati per codifica (X.690 §11.6).
    public static func set(_ items: [[UInt8]]) -> [UInt8] {
        let sorted = items.sorted { a, b in
            for (x, y) in zip(a, b) where x != y { return x < y }
            return a.count < b.count
        }
        return tlv(set, sorted.flatMap { $0 })
    }

    public static func integer(_ value: Int) -> [UInt8] {
        precondition(value >= 0)
        var bytes: [UInt8] = []
        var v = value
        repeat { bytes.insert(UInt8(v & 0xFF), at: 0); v >>= 8 } while v > 0
        if bytes[0] & 0x80 != 0 { bytes.insert(0, at: 0) }
        return tlv(integer, bytes)
    }

    public static func nullValue() -> [UInt8] { [null, 0x00] }

    public static func octetString(_ bytes: [UInt8]) -> [UInt8] { tlv(octetString, bytes) }

    public static func oid(_ dotted: String) -> [UInt8] {
        let parts = dotted.split(separator: ".").map { UInt64($0)! }
        precondition(parts.count >= 2)
        var body: [UInt8] = [UInt8(parts[0] * 40 + parts[1])]
        for var p in parts.dropFirst(2) {
            var chunk: [UInt8] = [UInt8(p & 0x7F)]
            p >>= 7
            while p > 0 { chunk.insert(UInt8(p & 0x7F) | 0x80, at: 0); p >>= 7 }
            body += chunk
        }
        return tlv(objectIdentifier, body)
    }

    public static func utcTime(_ date: Date) -> [UInt8] {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyMMddHHmmss'Z'"
        return tlv(utcTime, Array(f.string(from: date).utf8))
    }

    // MARK: Decoding

    public struct Node {
        public let tag: UInt8
        /// Byte completi del nodo (tag + lunghezza + contenuto).
        public let raw: ArraySlice<UInt8>
        public let content: ArraySlice<UInt8>

        public var isConstructed: Bool { tag & 0x20 != 0 }

        public func children() throws -> [Node] {
            var out: [Node] = []
            var idx = content.startIndex
            while idx < content.endIndex {
                let (node, next) = try DER.parse(content, at: idx)
                out.append(node)
                idx = next
            }
            return out
        }

        public func child(_ i: Int) throws -> Node {
            let c = try children()
            guard i < c.count else { throw DERError.unexpectedStructure("figlio \(i) mancante") }
            return c[i]
        }

        public var oidString: String? {
            guard tag == DER.objectIdentifier, let first = content.first else { return nil }
            var parts = [String(first / 40), String(first % 40)]
            var v: UInt64 = 0
            for b in content.dropFirst() {
                v = (v << 7) | UInt64(b & 0x7F)
                if b & 0x80 == 0 { parts.append(String(v)); v = 0 }
            }
            return parts.joined(separator: ".")
        }

        public var stringValue: String? {
            switch tag {
            case DER.utf8String, DER.printableString, DER.ia5String, 0x14, 0x1E:
                return String(decoding: content, as: UTF8.self)
            default: return nil
            }
        }

        public var dateValue: Date? {
            guard tag == DER.utcTime || tag == DER.generalizedTime else { return nil }
            let s = String(decoding: content, as: UTF8.self)
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = tag == DER.utcTime ? "yyMMddHHmmss'Z'" : "yyyyMMddHHmmss'Z'"
            return f.date(from: s)
        }
    }

    public static func parse(_ bytes: [UInt8]) throws -> Node {
        let (node, _) = try parse(bytes[...], at: 0)
        return node
    }

    public static func parse(_ bytes: ArraySlice<UInt8>, at start: Int) throws -> (Node, Int) {
        var i = start
        guard i < bytes.endIndex else { throw DERError.truncated }
        let tag = bytes[i]; i += 1
        guard tag & 0x1F != 0x1F else { throw DERError.unsupported("tag multi-byte") }
        guard i < bytes.endIndex else { throw DERError.truncated }
        var len = Int(bytes[i]); i += 1
        if len & 0x80 != 0 {
            let n = len & 0x7F
            guard n > 0, n <= 4, i + n <= bytes.endIndex else { throw DERError.unsupported("lunghezza") }
            len = 0
            for _ in 0..<n { len = (len << 8) | Int(bytes[i]); i += 1 }
        }
        guard i + len <= bytes.endIndex else { throw DERError.truncated }
        let node = Node(tag: tag, raw: bytes[start..<(i + len)], content: bytes[i..<(i + len)])
        return (node, i + len)
    }
}

public enum DERError: Error, CustomStringConvertible {
    case truncated
    case unsupported(String)
    case unexpectedStructure(String)

    public var description: String {
        switch self {
        case .truncated: return "Dati DER troncati"
        case .unsupported(let s): return "Formato DER non supportato (\(s))"
        case .unexpectedStructure(let s): return "Struttura DER inattesa (\(s))"
        }
    }
}

// MARK: - PEM

public enum PEM {
    /// Estrae i blocchi base64 di un file PEM. Se i dati sono già DER li restituisce così come sono.
    public static func blocks(from data: Data) -> [(label: String, der: Data)] {
        guard let text = String(data: data, encoding: .utf8), text.contains("-----BEGIN") else {
            return [("DER", data)]
        }
        var result: [(String, Data)] = []
        var label: String?
        var b64 = ""
        for line in text.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("-----BEGIN ") {
                label = String(t.dropFirst(11).dropLast(5)); b64 = ""
            } else if t.hasPrefix("-----END ") {
                if let l = label, let d = Data(base64Encoded: b64) { result.append((l, d)) }
                label = nil
            } else if label != nil, !t.contains(":") {
                b64 += t
            }
        }
        return result
    }
}
