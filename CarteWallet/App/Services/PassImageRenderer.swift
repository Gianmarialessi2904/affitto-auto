import UIKit
import WalletCore

/// Genera icon.png e logo.png del pass (iniziale del negozio su fondo colorato).
enum PassImageRenderer {
    static func images(storeName: String, background: RGBColor, foreground: RGBColor) -> [String: Data] {
        let initial = String(storeName.trimmingCharacters(in: .whitespaces).first ?? "C").uppercased()
        var out: [String: Data] = [:]
        for (suffix, scale) in [("", 1), ("@2x", 2), ("@3x", 3)] {
            out["icon\(suffix).png"] = icon(initial: initial, side: 29 * scale, bg: background, fg: foreground)
            out["logo\(suffix).png"] = logo(initial: initial, side: 50 * scale, bg: background, fg: foreground)
        }
        return out
    }

    private static func renderer(_ size: CGSize, opaque: Bool) -> UIGraphicsImageRenderer {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1 // dimensioni in pixel esatte
        format.opaque = opaque
        return UIGraphicsImageRenderer(size: size, format: format)
    }

    private static func drawLetter(_ s: String, in rect: CGRect, color: UIColor) {
        let font = UIFont.systemFont(ofSize: rect.height * 0.58, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let size = (s as NSString).size(withAttributes: attrs)
        let origin = CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2)
        (s as NSString).draw(at: origin, withAttributes: attrs)
    }

    private static func uiColor(_ c: RGBColor) -> UIColor { UIColor(red: c.r, green: c.g, blue: c.b, alpha: 1) }

    static func icon(initial: String, side: Int, bg: RGBColor, fg: RGBColor) -> Data {
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        return renderer(rect.size, opaque: true).pngData { ctx in
            uiColor(bg).setFill()
            ctx.fill(rect)
            drawLetter(initial, in: rect, color: uiColor(fg))
        }
    }

    /// Logo: cerchio col colore del testo e iniziale col colore di sfondo, su fondo trasparente.
    static func logo(initial: String, side: Int, bg: RGBColor, fg: RGBColor) -> Data {
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        return renderer(rect.size, opaque: false).pngData { _ in
            uiColor(fg).setFill()
            UIBezierPath(ovalIn: rect.insetBy(dx: CGFloat(side) * 0.04, dy: CGFloat(side) * 0.04)).fill()
            drawLetter(initial, in: rect, color: uiColor(bg))
        }
    }
}
