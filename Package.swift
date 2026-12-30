// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CryptoSweep",
    platforms: [
        .macOS(.v13)
    ],
    targets: [
        .executableTarget(
            name: "cryptosweep",
            path: "Sources/CryptoSweep",
            resources: [
                .copy("Resources/bip39-english.txt"),
                .copy("Resources/Locales")
            ]
        )
    ]
)