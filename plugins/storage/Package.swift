// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "storage",
    platforms: [.macOS(.v26)],
    dependencies: [.package(path: "..")],
    targets: [
        .executableTarget(
            name: "storage",
            dependencies: [.product(name: "IslandKit", package: "plugins")],
            path: "Sources"
        ),
    ]
)
