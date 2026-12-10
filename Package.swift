// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "agy-proxy",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(name: "AGYProxyCore", targets: ["AGYProxyCore"]),
        .executable(name: "AGYProxy", targets: ["AGYProxy"]),
    ],
    targets: [
        .target(
            name: "AGYProxyCore"
        ),
        .executableTarget(
            name: "AGYProxy",
            dependencies: ["AGYProxyCore"],
            swiftSettings: [
                .defaultIsolation(MainActor.self),
            ]
        ),
        .testTarget(
            name: "AGYProxyCoreTests",
            dependencies: ["AGYProxyCore"]
        ),
    ]
)
