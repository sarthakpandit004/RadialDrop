// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "RadialDrop",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "RadialDrop", path: "Sources/RadialDrop")
    ]
)
