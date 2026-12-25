// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AgentIsland",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "AgentIslandCore", targets: ["AgentIslandCore"]),
        .executable(name: "AgentIsland", targets: ["AgentIsland"])
    ],
    targets: [
        .target(
            name: "AgentIslandCore",
            path: "Sources/AgentIslandCore",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "AgentIsland",
            dependencies: ["AgentIslandCore"],
            path: "Sources/AgentIsland",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "AgentIslandTests",
            dependencies: ["AgentIslandCore"],
            path: "Tests/AgentIslandTests",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
