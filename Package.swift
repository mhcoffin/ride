// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Ride",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Ride", targets: ["RideApp"]) // run.sh packages the file with this name
    ],
    targets: [
        .executableTarget(
            name: "RideApp", // only starts the app: SwiftPM compiles an executable target twice in a test build
            dependencies: ["Ride"],
            path: "Sources/RideApp",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .target(
            name: "RideWorld",
            path: "Sources/RideWorld",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .target(
            name: "RideKelpWorld",
            dependencies: ["RideWorld"],
            path: "Sources/RideKelpWorld",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .target(
            name: "Ride", // saved window positions and Ride_Ride.bundle depend on this name
            dependencies: ["RideWorld", "RideKelpWorld"],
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
            dependencies: ["Ride", "RideWorld", "RideKelpWorld"],
            path: "Tests/RideTests",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
