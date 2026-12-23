// swift-tools-version: 6.0

import PackageDescription

/// Onion: a layered composition engine (images, text, shapes, SVG cards) and its renderer
let package = Package(
    name: "onion",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "onion", targets: ["onion"]),
    ],
    targets: [
        .target(name: "onion", path: "Sources"),
        .testTarget(name: "onionTests", dependencies: ["onion"], path: "Tests"),
    ],
    swiftLanguageModes: [.v5]
)
