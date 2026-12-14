import CoreImage
import UIKit
import Vision
import WalletCore

struct DetectedCode: Identifiable, Hashable {
    let id = UUID()
    let payload: String
    let format: CodeFormat
    /// Riquadro normalizzato (0…1, origine in basso a sinistra come in Vision).
    let boundingBox: CGRect
}

/// Decodifica di QR/codici a barre e OCR da un'immagine, tutto on-device con Vision.
enum BarcodeScannerService {
    enum ScanError: Error, LocalizedError {
        case invalidImage
        var errorDescription: String? { "Impossibile leggere l'immagine selezionata." }
    }

    static func detectCodes(in image: UIImage) async throws -> [DetectedCode] {
        guard let cg = image.cgImage ?? image.renderedCGImage() else { throw ScanError.invalidImage }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        return try await Task.detached(priority: .userInitiated) {
            var found = try BarcodeScannerService.detect(cg, orientation: orientation)
            if found.isEmpty, let upscaled = cg.scaled(by: 2) {
                // Secondo tentativo su immagine ingrandita: aiuta con codici piccoli negli screenshot.
                found = try BarcodeScannerService.detect(upscaled, orientation: orientation)
            }
            return found
        }.value
    }

    private static func detect(_ cg: CGImage, orientation: CGImagePropertyOrientation) throws -> [DetectedCode] {
        let request = VNDetectBarcodesRequest()
        if let all = try? request.supportedSymbologies() { request.symbologies = all }
        let handler = VNImageRequestHandler(cgImage: cg, orientation: orientation)
        try handler.perform([request])
        var seen = Set<String>()
        var out: [DetectedCode] = []
        for obs in request.results ?? [] {
            guard let payload = obs.payloadStringValue, !payload.isEmpty else { continue }
            let format = BarcodeScannerService.map(obs.symbology)
            let key = "\(format.rawValue)|\(payload)"
            guard seen.insert(key).inserted else { continue }
            out.append(DetectedCode(payload: payload, format: format, boundingBox: obs.boundingBox))
        }
        // Prima i codici più grandi (di solito quello della carta).
        return out.sorted { $0.boundingBox.width * $0.boundingBox.height > $1.boundingBox.width * $1.boundingBox.height }
    }

    static func map(_ s: VNBarcodeSymbology) -> CodeFormat {
        switch s {
        case .qr, .microQR: return .qr
        case .ean13: return .ean13
        case .ean8: return .ean8
        case .upce: return .upce
        case .code128, .gs1DataBar, .gs1DataBarExpanded, .gs1DataBarLimited: return .code128
        case .code39, .code39Checksum, .code39FullASCII, .code39FullASCIIChecksum: return .code39
        case .code93, .code93i: return .code93
        case .i2of5, .i2of5Checksum, .itf14: return .itf
        case .codabar: return .codabar
        case .pdf417, .microPDF417: return .pdf417
        case .aztec: return .aztec
        case .dataMatrix: return .dataMatrix
        default: return .code128
        }
    }

    /// Righe di testo riconosciute (italiano/inglese), dall'alto verso il basso.
    static func recognizeText(in image: UIImage) async -> [String] {
        guard let cg = image.cgImage ?? image.renderedCGImage() else { return [] }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        return await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["it-IT", "en-US"]
            request.usesLanguageCorrection = false
            let handler = VNImageRequestHandler(cgImage: cg, orientation: orientation)
            guard (try? handler.perform([request])) != nil else { return [] }
            return (request.results ?? [])
                .sorted { $0.boundingBox.maxY > $1.boundingBox.maxY }
                .compactMap { $0.topCandidates(1).first?.string }
        }.value
    }
}

// MARK: - Helpers immagine

extension UIImage {
    func renderedCGImage() -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in draw(at: .zero) }.cgImage
    }

    /// Ritaglia un riquadro normalizzato in coordinate Vision (origine in basso a sinistra).
    func crop(visionRect r: CGRect, padding: CGFloat = 0.02) -> UIImage? {
        guard let cg = cgImage ?? renderedCGImage() else { return nil }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        var rect = CGRect(x: (r.minX - padding) * w, y: (1 - r.maxY - padding) * h,
                          width: (r.width + 2 * padding) * w, height: (r.height + 2 * padding) * h)
        rect = rect.intersection(CGRect(x: 0, y: 0, width: w, height: h))
        guard !rect.isNull, let c = cg.cropping(to: rect) else { return nil }
        return UIImage(cgImage: c)
    }
}

extension CGImage {
    func scaled(by factor: CGFloat) -> CGImage? {
        let w = Int(CGFloat(width) * factor), h = Int(CGFloat(height) * factor)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .none
        ctx.draw(self, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }
}

extension CGImagePropertyOrientation {
    init(_ o: UIImage.Orientation) {
        switch o {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
