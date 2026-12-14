// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "nxshell",
    platforms: [.macOS("26.6")],
    products: [
        .executable(name: "nxshell", targets: ["nxshell"]),
        .library(name: "NXShellCore", targets: ["NXShellCore"]),
    ],
    targets: [
        .target(
            name: "NXShellCore",
            path: "Sources/NXShellCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "nxshell",
            dependencies: ["NXShellCore"],
            path: "Sources/nxshell",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "NXShellCoreTests",
            dependencies: ["NXShellCore"],
            path: "Tests/NXShellCoreTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
