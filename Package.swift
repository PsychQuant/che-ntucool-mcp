// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CheNtucoolMCP",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "CheNtucoolCore", targets: ["CheNtucoolCore"]),
        .executable(name: "CheNtucoolMCP", targets: ["CheNtucoolMCP"]),
        .executable(name: "che-ntucool", targets: ["che-ntucool"]),
    ],
    dependencies: [
        .package(url: "https://github.com/PsychQuant/che-mcp-kit-swift.git", .upToNextMinor(from: "0.3.0")),
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.3.0"),
    ],
    targets: [
        // Shared Canvas client: models, transport ladder (token → Safari
        // session), keychain access, course config. Both executables build on
        // this so there is exactly one implementation of "talk to NTU COOL".
        .target(
            name: "CheNtucoolCore"
        ),
        .executableTarget(
            name: "CheNtucoolMCP",
            dependencies: [
                "CheNtucoolCore",
                .product(name: "CheMCPKit", package: "che-mcp-kit-swift"),
            ],
            // Entitlements.plist is consumed by scripts/sign-and-notarize.sh at
            // release time, not compiled — exclude it so SwiftPM doesn't warn
            // about an unhandled resource.
            exclude: ["Entitlements.plist"]
        ),
        .executableTarget(
            name: "che-ntucool",
            dependencies: [
                "CheNtucoolCore",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            path: "Sources/CheNtucool",
            exclude: ["Entitlements.plist"]
        ),
        .testTarget(
            name: "CheNtucoolCoreTests",
            dependencies: ["CheNtucoolCore"]
        ),
        .testTarget(
            name: "CheNtucoolCLITests",
            dependencies: ["che-ntucool", "CheNtucoolCore"]
        ),
        .testTarget(
            name: "CheNtucoolMCPTests",
            dependencies: [
                "CheNtucoolMCP",
                "CheNtucoolCore",
                .product(name: "CheMCPKit", package: "che-mcp-kit-swift"),
            ]
        ),
    ]
)
