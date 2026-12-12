// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CueScreens",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "CueScreens", targets: ["CueScreens"]),
        .executable(name: "cuescreens-mcp", targets: ["CueScreensMCP"]),
    ],
    targets: [
        // The Claude connector: a stdio MCP server that forwards to the app.
        .executableTarget(
            name: "CueScreensMCP",
            path: "Sources/CueScreensMCP",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Blackmagic DeckLink output. Compiles a real driver when the Desktop
        // Video SDK headers are in Vendor/DeckLinkSDK/include, a stub otherwise.
        .target(
            name: "DeckLinkBridge",
            path: "Sources/DeckLinkBridge",
            cxxSettings: [.headerSearchPath("../../Vendor/DeckLinkSDK/include")],
            linkerSettings: [.linkedFramework("CoreFoundation")]
        ),
        // NDI in and out, by loading the NDI runtime at run time (no SDK to build).
        .target(name: "NDIBridge", path: "Sources/NDIBridge"),
        // The song catalog, Bible files and importers. New code is written in Swift 6 language mode here,
        // while the app target moves to it area by area.
        .target(
            name: "ChurchfrontKit",
            path: "Sources/ChurchfrontKit",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "CueScreens",
            dependencies: ["DeckLinkBridge", "NDIBridge", "ChurchfrontKit"],
            path: "Sources/CueScreens",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("CoreMIDI"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Network"),
            ]
        ),
    ]
)
