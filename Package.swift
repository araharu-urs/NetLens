// swift-tools-version: 6.3

import PackageDescription

let package = Package(
    name: "NetLens",
    platforms: [
        .iOS(.v17)
    ],
    products: [
        .library(
            name: "NetLens",
            targets: ["NetLens"]
        ),
    ],
    targets: [
        .target(
            name: "NetLens"
        ),
        .testTarget(
            name: "NetLensTests",
            dependencies: ["NetLens"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
