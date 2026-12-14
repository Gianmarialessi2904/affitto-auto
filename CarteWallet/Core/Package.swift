// swift-tools-version:5.9
// WalletCore: logica pura (DER, PKCS#7, ZIP, pass.json, encoder barcode)
// condivisa tra app e test. Nessuna dipendenza esterna.
import PackageDescription

let package = Package(
    name: "WalletCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "WalletCore", targets: ["WalletCore"]),
    ],
    targets: [
        .target(name: "WalletCore"),
        .testTarget(name: "WalletCoreTests", dependencies: ["WalletCore"]),
    ]
)
