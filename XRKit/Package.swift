// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "XRKit",
    platforms: [
        .iOS(.v18)
    ],
    products: [
        .library(name: "XRKit", targets: ["XRKit"])
    ],
    targets: [
        .target(
            name: "XRKit",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "XRKitTests",
            dependencies: ["XRKit"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        )
    ]
)
