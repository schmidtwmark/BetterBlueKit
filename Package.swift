// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "BetterBlueKit",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
        .watchOS(.v11)
    ],
    products: [
        .library(
            name: "BetterBlueKit",
            targets: ["BetterBlueKit"]
        ),
        .library(
            name: "BetterBlueKitC",
            type: .dynamic,
            targets: ["BetterBlueKitC"]
        ),
        .executable(
            name: "bbcli",
            targets: ["bbcli"]
        )
    ],
    dependencies: [
        // Used on Linux where Apple's CryptoKit is unavailable; on Apple
        // platforms BetterBlueKit imports system CryptoKit directly.
        .package(url: "https://github.com/apple/swift-crypto.git", from: "3.10.0"),
        // Commented out for local-package use: the SwiftLint build tool
        // plugin conflicts with the main BetterBlue project build.
        // Uncomment when pushing upstream to the standalone repo.
        // .package(url: "https://github.com/SimplyDanny/SwiftLintPlugins", from: "0.61.0")
    ],
    targets: [
        .target(
            name: "BetterBlueKit",
            dependencies: [
                .product(
                    name: "Crypto",
                    package: "swift-crypto",
                    condition: .when(platforms: [.linux, .android, .windows, .openbsd, .wasi])
                )
            ],
            path: "Sources/BetterBlueKit",
            resources: [
                // Bundles the shared troubleshooting document so the main
                // app and Watch app can both surface it in-UI via
                // `TroubleshootingDocument.markdown`. The file at the
                // repo root is a symlink to the same source so GitHub
                // renders it at its standard location.
                .process("Resources")
            ],
            swiftSettings: [
                .define("DEBUG", .when(configuration: .debug)),
                .define("RELEASE", .when(configuration: .release))
            ],
            // plugins: [.plugin(name: "SwiftLintBuildToolPlugin", package: "SwiftLintPlugins")],
        ),
        .target(
            name: "CBetterBlueKit",
            path: "Sources/CBetterBlueKit",
            publicHeadersPath: "include"
        ),
        .target(
            name: "BetterBlueKitC",
            dependencies: ["BetterBlueKit", "CBetterBlueKit"],
            path: "Sources/BetterBlueKitC"
        ),
        .executableTarget(
            name: "bbcli",
            dependencies: ["BetterBlueKit"],
            path: "Sources/BBCLI"
        ),
        .testTarget(
            name: "BetterBlueKitTests",
            dependencies: ["BetterBlueKit", "BetterBlueKitC", "CBetterBlueKit"]
        )
    ],
    swiftLanguageModes: [.v5, .v6],
)
