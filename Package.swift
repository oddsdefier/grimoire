// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Grimoire",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Grimoire", targets: ["Grimoire"])],
    targets: [
        .target(name: "GrimoireCore"),
        .executableTarget(name: "Grimoire", dependencies: ["GrimoireCore"]),
        .testTarget(name: "GrimoireCoreTests", dependencies: ["GrimoireCore"])
    ]
)
