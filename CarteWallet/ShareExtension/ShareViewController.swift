import UIKit
import UniformTypeIdentifiers

/// Riceve un'immagine condivisa da un'altra app (es. screenshot dalla app del negozio)
/// e la deposita nella cartella condivisa: l'app Carte la importa alla prossima apertura.
final class ShareViewController: UIViewController {
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .large)

    enum ShareError: Error, LocalizedError {
        case noImage, unreadable
        var errorDescription: String? {
            switch self {
            case .noImage: return "Nessuna immagine ricevuta."
            case .unreadable: return "Impossibile leggere l'immagine condivisa."
            }
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        titleLabel.font = .preferredFont(forTextStyle: .title2)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0
        titleLabel.text = "Carte"

        detailLabel.font = .preferredFont(forTextStyle: .body)
        detailLabel.adjustsFontForContentSizeCategory = true
        detailLabel.textAlignment = .center
        detailLabel.numberOfLines = 0
        detailLabel.textColor = .secondaryLabel

        var config = UIButton.Configuration.filled()
        config.title = "Fine"
        let done = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in self?.finish() })

        let stack = UIStackView(arrangedSubviews: [titleLabel, spinner, detailLabel, done])
        stack.axis = .vertical
        stack.spacing = 20
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
        ])

        spinner.startAnimating()
        Task { await handleInput() }
    }

    @MainActor
    private func handleInput() async {
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        do {
            guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) })
            else { throw ShareError.noImage }
            let data = try await loadImageData(provider)
            try SharedInbox.save(data, fileExtension: "img")
            titleLabel.text = "Screenshot salvato ✓"
            detailLabel.text = "Apri l'app Carte: troverai la nuova carta pronta da confermare."
        } catch {
            titleLabel.text = "Non è stato possibile importare"
            detailLabel.text = error.localizedDescription
        }
        spinner.stopAnimating()
        spinner.isHidden = true
    }

    private func loadImageData(_ provider: NSItemProvider) async throws -> Data {
        try await withCheckedThrowingContinuation { cont in
            provider.loadItem(forTypeIdentifier: UTType.image.identifier, options: nil) { item, error in
                if let error { cont.resume(throwing: error); return }
                if let url = item as? URL, let data = try? Data(contentsOf: url) {
                    cont.resume(returning: data)
                } else if let data = item as? Data {
                    cont.resume(returning: data)
                } else if let image = item as? UIImage, let data = image.pngData() {
                    cont.resume(returning: data)
                } else {
                    cont.resume(throwing: ShareError.unreadable)
                }
            }
        }
    }

    private func finish() {
        extensionContext?.completeRequest(returningItems: nil)
    }
}
