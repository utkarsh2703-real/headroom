// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Headroom",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "HeadroomCore", targets: ["HeadroomCore"]),
        .executable(name: "Headroom", targets: ["Headroom"]),
    ],
    targets: [
        .target(name: "HeadroomCore"),
        .executableTarget(
            name: "Headroom",
            dependencies: ["HeadroomCore"]
        ),
        .testTarget(
            name: "HeadroomCoreTests",
            dependencies: ["HeadroomCore"]
        ),
        .testTarget(
            name: "HeadroomAppTests",
            dependencies: ["Headroom", "HeadroomCore"]
        ),
    ]
)
