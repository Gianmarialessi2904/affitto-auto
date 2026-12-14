import SwiftUI
import VisionKit
import WalletCore

/// Fotocamera che riconosce il primo QR/codice a barre inquadrato e scatta una foto (per l'OCR).
struct CameraScannerView: View {
    var onScan: (String, CodeFormat, UIImage?) -> Void
    @Environment(\.dismiss) private var dismiss

    static var isAvailable: Bool {
        DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    }

    var body: some View {
        ZStack(alignment: .top) {
            if Self.isAvailable {
                DataScannerRepresentable { payload, format, photo in
                    dismiss()
                    onScan(payload, format, photo)
                }
                .ignoresSafeArea()
            } else {
                ContentUnavailableView("Fotocamera non disponibile", systemImage: "camera.fill",
                                       description: Text("Consenti l'accesso alla fotocamera in Impostazioni › Carte, oppure usa uno screenshot."))
            }
            HStack {
                Text("Inquadra il QR o il codice a barre")
                    .font(.headline)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.headline).padding(10)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel("Annulla")
            }
            .padding()
        }
    }
}

private struct DataScannerRepresentable: UIViewControllerRepresentable {
    var onScan: (String, CodeFormat, UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onScan: onScan) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(recognizedDataTypes: [.barcode()], qualityLevel: .accurate,
                                           recognizesMultipleItems: false, isHighFrameRateTrackingEnabled: false,
                                           isPinchToZoomEnabled: true, isGuidanceEnabled: true,
                                           isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {
        if !vc.isScanning { try? vc.startScanning() }
    }

    static func dismantleUIViewController(_ vc: DataScannerViewController, coordinator: Coordinator) {
        vc.stopScanning()
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onScan: (String, CodeFormat, UIImage?) -> Void
        private var handled = false

        init(onScan: @escaping (String, CodeFormat, UIImage?) -> Void) { self.onScan = onScan }

        func dataScanner(_ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            guard !handled else { return }
            for item in addedItems {
                guard case .barcode(let barcode) = item, let payload = barcode.payloadStringValue else { continue }
                handled = true
                let format = BarcodeScannerService.map(barcode.observation.symbology)
                Task { @MainActor in
                    let photo = try? await scanner.capturePhoto()
                    scanner.stopScanning()
                    onScan(payload, format, photo)
                }
                return
            }
        }
    }
}
