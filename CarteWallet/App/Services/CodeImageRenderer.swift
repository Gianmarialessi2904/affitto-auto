import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import WalletCore

/// Disegna il codice di una carta come immagine nitida (1 pixel = 1 modulo),
/// da ingrandire in SwiftUI con `.interpolation(.none)`.
enum CodeImageRenderer {
    struct Rendered {
        let image: UIImage
        /// Formato effettivamente disegnato (può differire per formati non generabili).
        let format: CodeFormat
        var isApproximation: Bool
    }

    enum RenderError: Error, LocalizedError {
        case failed
        var errorDescription: String? { "Impossibile generare il codice." }
    }

    private static let context = CIContext(options: [.useSoftwareRenderer: false])

    /// Formato con cui disegnare in app: originale se possibile, altrimenti il più vicino.
    static func renderFormat(for f: CodeFormat) -> CodeFormat {
        switch f {
        case .upce, .code93, .codabar: return .code128
        case .dataMatrix: return .qr
        default: return f
        }
    }

    static func render(format: CodeFormat, value: String) throws -> Rendered {
        let target = renderFormat(for: format)
        let image: UIImage
        if let modules = try LinearBarcode.modules(for: target, value: value) {
            image = try linearImage(modules)
        } else {
            image = try coreImage(format: target, value: value)
        }
        return Rendered(image: image, format: target, isApproximation: target != format)
    }

    private static func coreImage(format: CodeFormat, value: String) throws -> UIImage {
        let output: CIImage?
        switch format {
        case .qr:
            let f = CIFilter.qrCodeGenerator()
            f.message = Data(value.utf8)
            f.correctionLevel = "M"
            output = f.outputImage
        case .pdf417:
            let f = CIFilter.pdf417BarcodeGenerator()
            f.message = Data(value.utf8)
            output = f.outputImage
        case .aztec:
            let f = CIFilter.aztecCodeGenerator()
            f.message = Data(value.utf8)
            f.correctionLevel = 23
            output = f.outputImage
        default: // Code 128
            guard let data = value.data(using: .ascii) else { throw RenderError.failed }
            let f = CIFilter.code128BarcodeGenerator()
            f.message = data
            f.quietSpace = 0
            f.barcodeHeight = 1
            output = f.outputImage
        }
        guard let ci = output, let cg = context.createCGImage(ci, from: ci.extent) else { throw RenderError.failed }
        return UIImage(cgImage: cg)
    }

    private static func linearImage(_ modules: [Bool]) throws -> UIImage {
        let width = modules.count, height = 1
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue) else { throw RenderError.failed }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(gray: 0, alpha: 1)
        for (x, isBar) in modules.enumerated() where isBar {
            ctx.fill(CGRect(x: x, y: 0, width: 1, height: height))
        }
        guard let cg = ctx.makeImage() else { throw RenderError.failed }
        return UIImage(cgImage: cg)
    }
}
