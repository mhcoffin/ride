// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Ride",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Ride", targets: ["Ride"])
    ],
    targets: [
        .executableTarget(
            name: "Ride",
            path: "Sources/Ride",
            resources: [
                .copy("Resources/Shaders"), // compiled at runtime, so copied verbatim
                .copy("Resources/Textures"),
                .copy("Resources/Strava")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("ModelIO"),
                .linkedFramework("ImageIO"),
                .linkedFramework("CoreBluetooth"),
                .linkedFramework("WebKit"),
                .linkedFramework("AuthenticationServices"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .testTarget(
            name: "RideTests",
            dependencies: ["Ride"],
            path: "Tests/RideTests",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
