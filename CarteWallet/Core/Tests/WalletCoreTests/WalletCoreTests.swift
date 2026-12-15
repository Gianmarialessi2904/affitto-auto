import Foundation
import XCTest
@testable import WalletCore

final class HashTests: XCTestCase {
    func testSHA1() {
        XCTAssertEqual(Hash.hex(Hash.sha1(Data("abc".utf8))), "a9993e364706816aba3e25717850c26c9cd0d89d")
        XCTAssertEqual(Hash.hex(SoftHash.sha1(Array("abc".utf8))), "a9993e364706816aba3e25717850c26c9cd0d89d")
        XCTAssertEqual(Hash.hex(SoftHash.sha1([])), "da39a3ee5e6b4b0d3255bfef95601890afd80709")
    }

    func testSHA256() {
        XCTAssertEqual(Hash.hex(SoftHash.sha256(Array("abc".utf8))),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        let long = [UInt8](repeating: 0x61, count: 1000)
        XCTAssertEqual(Hash.hex(SoftHash.sha256(long)), Hash.hex(Hash.sha256(Data(long))))
    }

    func testCRC32() {
        XCTAssertEqual(CRC32.checksum(Data("123456789".utf8)), 0xCBF43926)
    }
}

final class DERTests: XCTestCase {
    func testOIDRoundTrip() throws {
        for oid in ["1.2.840.113549.1.7.2", "2.16.840.1.101.3.4.2.1", "0.9.2342.19200300.100.1.1"] {
            let node = try DER.parse(DER.oid(oid))
            XCTAssertEqual(node.oidString, oid)
        }
    }

    func testLongLength() throws {
        let content = [UInt8](repeating: 7, count: 300)
        let enc = DER.octetString(content)
        XCTAssertEqual(Array(enc.prefix(4)), [0x04, 0x82, 0x01, 0x2C])
        XCTAssertEqual(Array(try DER.parse(enc).content), content)
    }

    func testSetIsSorted() {
        let s = DER.set([[0x30, 0x01, 0x05], [0x02, 0x01, 0x01]])
        XCTAssertEqual(s, [0x31, 0x06, 0x02, 0x01, 0x01, 0x30, 0x01, 0x05])
    }
}

final class BarcodeTests: XCTestCase {
    func testEAN13() throws {
        XCTAssertEqual(try LinearBarcode.normalizeGTIN("400638133393", length: 13), "4006381333931")
        XCTAssertThrowsError(try LinearBarcode.normalizeGTIN("4006381333932", length: 13))
        let m = try LinearBarcode.ean13("4006381333931")
        XCTAssertEqual(m.count, 95)
        // Guardie: 101 ... 01010 ... 101
        XCTAssertEqual(Array(m.prefix(3)), [true, false, true])
        XCTAssertEqual(Array(m[45..<50]), [false, true, false, true, false])
        XCTAssertEqual(Array(m.suffix(3)), [true, false, true])
        // Prima cifra 4 → parità LGLLGG; seconda cifra (0) codificata L = 0001101
        XCTAssertEqual(m[3..<10].map { $0 ? "1" : "0" }.joined(), "0001101")
    }

    func testEAN8AndUPC() throws {
        XCTAssertEqual(try LinearBarcode.ean8("9638507").count, 67) // cifra di controllo calcolata
        XCTAssertEqual(try LinearBarcode.upcA("03600029145").count, 95)
    }

    func testCode39() throws {
        let m = try LinearBarcode.code39("AB12")
        // 6 caratteri (con * iniziale e finale) × 15 moduli + 5 spazi
        XCTAssertEqual(m.count, 6 * 15 + 5)
        XCTAssertThrowsError(try LinearBarcode.code39("abc*"))
    }

    func testITF() throws {
        let m = try LinearBarcode.itf("12345")
        // start(4) + 3 coppie × (2 × (3 larghe ×3 + 2 strette)) = 3×18 + stop(5)
        XCTAssertEqual(m.count, 4 + 3 * 18 + 5)
    }

    func testWalletMapping() {
        XCTAssertEqual(CodeFormat.qr.walletFormat, .qr)
        XCTAssertEqual(CodeFormat.ean13.walletFormat, .code128)
        XCTAssertFalse(CodeFormat.ean13.walletFormatIsExact)
        XCTAssertNotNil(CodeFormat.ean13.walletConversionNote)
    }
}

final class HeuristicsTests: XCTestCase {
    func testStoreAndNumber() {
        let s = CardTextHeuristics.suggestions(
            from: ["Codice Personale", "DESPAR", "Titolare: Mario Rossi", "N. 1234 567"], codePayload: "0400000000001")
        XCTAssertEqual(s.storeName, "Despar")
        XCTAssertEqual(s.cardNumber, "1234567")
        XCTAssertEqual(s.holder, "Mario Rossi")
        XCTAssertFalse(s.looksDynamic)
    }

    func testDynamic() {
        let s = CardTextHeuristics.suggestions(from: ["Il codice è valido per 30 secondi"], codePayload: "x")
        XCTAssertTrue(s.looksDynamic)
        XCTAssertTrue(CardTextHeuristics.looksLikeToken("eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abcdefghijk"))
    }

    func testColor() {
        let c = RGBColor(hex: "#1E7B34")!
        XCTAssertEqual(c.hex, "#1E7B34")
        XCTAssertEqual(c.cssRGB, "rgb(30, 123, 52)")
        XCTAssertEqual(c.contrastingText, .white)
    }

    func testBackupRoundTrip() throws {
        let card = LibraryBackup.Card(id: UUID(), storeName: "Negozio", holder: "", cardNumber: "123",
                                      codeFormat: .ean13, codeValue: "4006381333931", backgroundHex: "#00FF00",
                                      foregroundHex: "#FFFFFF", createdAt: Date(timeIntervalSince1970: 0),
                                      sortIndex: 0, passSerial: "S", notes: nil, screenshot: Data([1, 2, 3]))
        let data = try LibraryBackup(cards: [card]).encoded()
        let back = try LibraryBackup.decode(data)
        XCTAssertEqual(back.cards.first?.codeFormat, .ean13)
        XCTAssertEqual(back.cards.first?.screenshot, Data([1, 2, 3]))
        XCTAssertNil(back.cards.first?.logoSymbol)
    }

    /// I backup creati prima della personalizzazione restano leggibili.
    func testOldBackupWithoutCustomization() throws {
        let json = """
        {"version":1,"exportedAt":"2026-12-14T10:00:00Z","cards":[{"id":"9F1C2B4E-1111-2222-3333-444455556666",
        "storeName":"Negozio","holder":"","cardNumber":"1","codeFormat":"qr","codeValue":"X",
        "backgroundHex":"#000000","foregroundHex":"#FFFFFF","createdAt":"2026-12-14T10:00:00Z",
        "sortIndex":0,"passSerial":"S"}]}
        """
        let b = try LibraryBackup.decode(Data(json.utf8))
        XCTAssertNil(b.cards[0].logoImage)
        XCTAssertNil(b.cards[0].hideStoreName)
    }

    func testLogoTextOptional() throws {
        var c = PassContent(serialNumber: "S", storeName: "Negozio", holder: "", cardNumber: "1", codeFormat: .qr,
                            codeValue: "X", background: .black, foreground: .white)
        let id = PassIdentity(passTypeIdentifier: "pass.x", teamIdentifier: "T")
        var json = try JSONSerialization.jsonObject(with: PassBuilder.passJSON(c, identity: id)) as! [String: Any]
        XCTAssertEqual(json["logoText"] as? String, "Negozio")
        c.showStoreNameNextToLogo = false
        json = try JSONSerialization.jsonObject(with: PassBuilder.passJSON(c, identity: id)) as! [String: Any]
        XCTAssertNil(json["logoText"])
        XCTAssertEqual(json["organizationName"] as? String, "Negozio")
    }
}

/// Test end-to-end della firma: richiede le fixture generate da `Tests/run-linux-tests.sh`
/// (CA di prova + certificato "Pass Type ID" di prova + chiave). Senza fixture viene saltato.
final class PassSigningTests: XCTestCase {
    var fixtures: URL? {
        ProcessInfo.processInfo.environment["WALLETCORE_FIXTURES"].map { URL(fileURLWithPath: $0) }
    }

    func testCertificateParsing() throws {
        guard let dir = fixtures else { throw XCTSkip("fixture assenti") }
        let cert = try X509Certificate(der: Data(contentsOf: dir.appendingPathComponent("pass.cer")))
        let ca = try X509Certificate(der: Data(contentsOf: dir.appendingPathComponent("wwdr.cer")))
        XCTAssertEqual(cert.passTypeIdentifier, "pass.test.cartewallet")
        XCTAssertEqual(cert.teamIdentifier, "TEAM123456")
        XCTAssertTrue(cert.isRSA)
        XCTAssertFalse(cert.isExpired())
        XCTAssertTrue(cert.isIssued(by: ca))
        XCTAssertFalse(ca.isIssued(by: cert))

        let pkcs1 = try RSAPrivateKeyLoader.pkcs1DER(from: Data(contentsOf: dir.appendingPathComponent("pass.key.pem")))
        XCTAssertEqual(RSAPrivateKeyLoader.modulusBits(pkcs1: pkcs1), 2048)
    }

    func testBuildSignedPass() throws {
        guard let dir = fixtures else { throw XCTSkip("fixture assenti") }
        #if os(Linux)
        let cert = try X509Certificate(der: Data(contentsOf: dir.appendingPathComponent("pass.cer")))
        let ca = try X509Certificate(der: Data(contentsOf: dir.appendingPathComponent("wwdr.cer")))
        let keyPath = dir.appendingPathComponent("pass.key.pem").path

        let signer = CMSSigner(signerCertificate: cert, chain: [ca]) { message in
            let input = dir.appendingPathComponent("tbs.bin")
            let output = dir.appendingPathComponent("sig.bin")
            try message.write(to: input)
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
            p.arguments = ["dgst", "-sha256", "-sign", keyPath, "-out", output.path, input.path]
            try p.run(); p.waitUntilExit()
            return try Data(contentsOf: output)
        }

        let content = PassContent(serialNumber: "TEST-0001", storeName: "Negozio di prova", holder: "Mario Rossi",
                                  cardNumber: "1234567", codeFormat: .qr, codeValue: "0400000000001",
                                  background: RGBColor(hex: "#1E7B34")!, foreground: .white)
        let json = try PassBuilder.passJSON(content, identity: PassIdentity(passTypeIdentifier: "pass.test.cartewallet",
                                                                            teamIdentifier: "TEAM123456"))
        let pkpass = try PassBuilder.package(passJSON: json,
                                             images: ["icon.png": Data([0x89, 0x50, 0x4E, 0x47]),
                                                      "icon@2x.png": Data([0x89, 0x50, 0x4E, 0x47, 1])],
                                             signer: signer)
        try pkpass.write(to: dir.appendingPathComponent("test.pkpass"))
        XCTAssertGreaterThan(pkpass.count, 1000)
        #else
        throw XCTSkip("la firma con openssl è usata solo nei test Linux")
        #endif
    }
}
