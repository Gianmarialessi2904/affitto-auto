import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import WalletCore

/// Genera le immagini del pass: icon.png, logo.png e (se scelta) strip.png.
/// Il logo può essere una foto caricata, un'icona di sistema o l'iniziale del negozio.
enum PassImageRenderer {
    static func images(storeName: String, background: RGBColor, foreground: RGBColor,
                       artwork: CardArtwork = CardArtwork()) -> [String: Data] {
        let initial = String(storeName.trimmingCharacters(in: .whitespaces).first ?? "C").uppercased()
        let photo = artwork.logoImage.flatMap(UIImage.init(data:))
        let symbol = artwork.logoSymbol.flatMap(symbolImage)
        let strip = artwork.stripImage.flatMap(UIImage.init(data:))
        let bg = uiColor(background), fg = uiColor(foreground)

        var out: [String: Data] = [:]
        for (suffix, scale) in [("", 1), ("@2x", 2), ("@3x", 3)] {
            let s = CGFloat(scale)
            out["icon\(suffix).png"] = icon(side: 29 * s, bg: bg, fg: fg, initial: initial, photo: photo, symbol: symbol)
            out["logo\(suffix).png"] = logo(height: 50 * s, bg: bg, fg: fg, initial: initial, photo: photo, symbol: symbol)
            if let strip {
                // Dimensioni Apple per la strip di una storeCard: 375×123 punti.
                out["strip\(suffix).png"] = renderer(CGSize(width: 375 * s, height: 123 * s), opaque: true).pngData { ctx in
                    draw(strip, in: ctx.format.bounds, fill: true)
                }
            }
        }
        return out
    }

    // MARK: Disegno

    private static func renderer(_ size: CGSize, opaque: Bool) -> UIGraphicsImageRenderer {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1 // dimensioni in pixel esatte
        format.opaque = opaque
        return UIGraphicsImageRenderer(size: size, format: format)
    }

    private static func uiColor(_ c: RGBColor) -> UIColor { UIColor(red: c.r, green: c.g, blue: c.b, alpha: 1) }

    static func symbolImage(_ name: String) -> UIImage? {
        UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 200, weight: .semibold))
    }

    /// Disegna l'immagine centrata nel riquadro, adattata (fit) o a riempimento (fill).
    static func draw(_ image: UIImage, in rect: CGRect, fill: Bool) {
        guard image.size.width > 0, image.size.height > 0 else { return }
        let sx = rect.width / image.size.width, sy = rect.height / image.size.height
        let k = fill ? max(sx, sy) : min(sx, sy)
        let size = CGSize(width: image.size.width * k, height: image.size.height * k)
        image.draw(in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                              width: size.width, height: size.height))
    }

    private static func drawLetter(_ s: String, in rect: CGRect, color: UIColor) {
        let font = UIFont.systemFont(ofSize: rect.height * 0.58, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let size = (s as NSString).size(withAttributes: attrs)
        (s as NSString).draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2),
                             withAttributes: attrs)
    }

    /// Icona (notifiche, schermata di blocco): quadrata, opaca.
    private static func icon(side: CGFloat, bg: UIColor, fg: UIColor, initial: String,
                             photo: UIImage?, symbol: UIImage?) -> Data {
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        return renderer(rect.size, opaque: true).pngData { ctx in
            bg.setFill()
            ctx.fill(rect)
            if let photo {
                draw(photo, in: rect, fill: true)
            } else if let symbol {
                draw(symbol.withTintColor(fg, renderingMode: .alwaysOriginal), in: rect.insetBy(dx: side * 0.2, dy: side * 0.2), fill: false)
            } else {
                drawLetter(initial, in: rect, color: fg)
            }
        }
    }

    /// Logo in alto a sinistra del pass: altezza 50 punti, larghezza fino a 160, fondo trasparente.
    private static func logo(height: CGFloat, bg: UIColor, fg: UIColor, initial: String,
                             photo: UIImage?, symbol: UIImage?) -> Data {
        if let photo, photo.size.height > 0 {
            let aspect = photo.size.width / photo.size.height
            let size = CGSize(width: min(max(height * aspect, height * 0.4), height * 3.2), height: height)
            return renderer(size, opaque: false).pngData { ctx in
                draw(photo, in: ctx.format.bounds, fill: false)
            }
        }
        let rect = CGRect(x: 0, y: 0, width: height, height: height)
        return renderer(rect.size, opaque: false).pngData { _ in
            if let symbol {
                draw(symbol.withTintColor(fg, renderingMode: .alwaysOriginal), in: rect.insetBy(dx: height * 0.08, dy: height * 0.08), fill: false)
            } else {
                fg.setFill()
                UIBezierPath(ovalIn: rect.insetBy(dx: height * 0.04, dy: height * 0.04)).fill()
                drawLetter(initial, in: rect, color: bg)
            }
        }
    }
}

/// Preparazione delle immagini scelte dall'utente: ridimensionate per non appesantire libreria e pass.
enum ImageTools {
    /// Logo: max 600 px sul lato lungo, PNG (conserva la trasparenza).
    static func preparedLogo(from data: Data) -> Data? {
        guard let img = UIImage(data: data) else { return nil }
        return resized(img, maxSide: 600, opaque: false).pngData()
    }

    /// Immagine di sfondo: max 1200 px di larghezza, JPEG.
    static func preparedStrip(from data: Data) -> Data? {
        guard let img = UIImage(data: data) else { return nil }
        return resized(img, maxSide: 1200, opaque: true).jpegData(compressionQuality: 0.85)
    }

    private static func resized(_ img: UIImage, maxSide: CGFloat, opaque: Bool) -> UIImage {
        let longest = max(img.size.width * img.scale, img.size.height * img.scale)
        let k = min(1, maxSide / max(longest, 1))
        let size = CGSize(width: (img.size.width * img.scale * k).rounded(), height: (img.size.height * img.scale * k).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = opaque
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            img.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// Colore medio dell'immagine (per proporre un colore di sfondo coerente con il logo).
    static func averageColor(of data: Data) -> RGBColor? {
        guard let ci = CIImage(data: data) else { return nil }
        let f = CIFilter.areaAverage()
        f.inputImage = ci
        f.extent = ci.extent
        guard let out = f.outputImage else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        CIContext().render(out, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        guard px[3] > 0 else { return nil }
        // Pixel premoltiplicati: riporto al colore pieno.
        let a = Double(px[3]) / 255
        return RGBColor(r: Double(px[0]) / 255 / a, g: Double(px[1]) / 255 / a, b: Double(px[2]) / 255 / a)
    }
}
