// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LumaSweep",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "LumaSweep", targets: ["LumaSweep"])],
    targets: [
        .executableTarget(name: "LumaSweep"),
        .testTarget(name: "LumaSweepTests", dependencies: ["LumaSweep"])
    ]
)
