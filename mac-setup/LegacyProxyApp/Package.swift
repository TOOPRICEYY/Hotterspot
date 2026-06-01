// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "LegacyProxyApp",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "LegacyProxyApp", targets: ["LegacyProxyApp"])
    ],
    targets: [
        .executableTarget(
            name: "LegacyProxyApp",
            linkerSettings: [
                .linkedFramework("AppKit")
            ]
        )
    ]
)
