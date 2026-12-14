import Foundation

/// Writer ZIP minimale (metodo "stored", senza compressione): sufficiente per un .pkpass,
/// che è un normale archivio ZIP. Evita dipendenze esterne.
public struct ZipWriter {
    private struct Entry {
        let name: [UInt8]
        let crc: UInt32
        let size: UInt32
        let offset: UInt32
    }

    private var data = Data()
    private var entries: [Entry] = []
    // 1 gennaio 2020, 00:00 in formato MS-DOS: data fissa → archivi riproducibili.
    private let dosTime: UInt16 = 0
    private let dosDate: UInt16 = UInt16((2020 - 1980) << 9 | 1 << 5 | 1)

    public init() {}

    public mutating func add(_ name: String, _ content: Data) {
        let nameBytes = Array(name.utf8)
        let crc = CRC32.checksum(content)
        let offset = UInt32(data.count)
        data.append(le32(0x04034b50))
        data.append(le16(20))            // versione necessaria
        data.append(le16(0x0800))        // flag: nomi UTF-8
        data.append(le16(0))             // metodo: stored
        data.append(le16(dosTime)); data.append(le16(dosDate))
        data.append(le32(crc))
        data.append(le32(UInt32(content.count))); data.append(le32(UInt32(content.count)))
        data.append(le16(UInt16(nameBytes.count))); data.append(le16(0))
        data.append(contentsOf: nameBytes)
        data.append(content)
        entries.append(Entry(name: nameBytes, crc: crc, size: UInt32(content.count), offset: offset))
    }

    public func finalize() -> Data {
        var out = data
        let cdStart = UInt32(out.count)
        for e in entries {
            out.append(le32(0x02014b50))
            out.append(le16(20)); out.append(le16(20))
            out.append(le16(0x0800)); out.append(le16(0))
            out.append(le16(dosTime)); out.append(le16(dosDate))
            out.append(le32(e.crc)); out.append(le32(e.size)); out.append(le32(e.size))
            out.append(le16(UInt16(e.name.count)))
            out.append(le16(0)); out.append(le16(0)); out.append(le16(0)); out.append(le16(0))
            out.append(le32(0)); out.append(le32(e.offset))
            out.append(contentsOf: e.name)
        }
        let cdSize = UInt32(out.count) - cdStart
        out.append(le32(0x06054b50))
        out.append(le16(0)); out.append(le16(0))
        out.append(le16(UInt16(entries.count))); out.append(le16(UInt16(entries.count)))
        out.append(le32(cdSize)); out.append(le32(cdStart))
        out.append(le16(0))
        return out
    }

    private func le16(_ v: UInt16) -> Data { Data([UInt8(v & 0xFF), UInt8(v >> 8)]) }
    private func le32(_ v: UInt32) -> Data {
        Data([UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8(v >> 24)])
    }
}

public enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { i in
        var c = UInt32(i)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    public static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for b in data { crc = table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFFFFFF
    }
}
