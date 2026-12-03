// swift-tools-version:5.9
// NoXray — a lightweight, native macOS client for Xray-core.
import PackageDescription

let package = Package(
    name: "NoXray",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "NoXray", targets: ["NoXray"]),
        .executable(name: "NoXrayHelper", targets: ["NoXrayHelper"]),
    ],
    targets: [
        // Pure Foundation code: models, share-link parsing, subscription decoding,
        // Xray config generation. Builds on Linux too, so it can be unit tested anywhere.
        .target(
            name: "NoXrayCore",
            path: "Sources/NoXrayCore"
        ),
        // The SwiftUI/AppKit menu bar app.
        .executableTarget(
            name: "NoXray",
            dependencies: ["NoXrayCore"],
            path: "Sources/NoXray"
        ),
        // Tiny root helper (installed once with an admin prompt) for the pf kill switch.
        .executableTarget(
            name: "NoXrayHelper",
            path: "Sources/NoXrayHelper"
        ),
        .testTarget(
            name: "NoXrayCoreTests",
            dependencies: ["NoXrayCore"],
            path: "Tests/NoXrayCoreTests"
        ),
    ]
)
