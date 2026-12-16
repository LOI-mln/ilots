// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Ilots",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Ilots", path: "Sources/Ilots")
    ]
)
