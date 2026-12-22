// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Deckle",
    platforms: [.macOS("26.0")],
    targets: [.executableTarget(name: "Deckle", path: "Sources/Deckle")]
)
