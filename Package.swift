// swift-tools-version: 6.0
import Foundation
import PackageDescription

let proPath = ProcessInfo.processInfo.environment["AGENT_ISLAND_PRO_PATH"]?
    .trimmingCharacters(in: .whitespacesAndNewlines)
let hasProAddon = proPath.map { !$0.isEmpty && FileManager.default.fileExists(atPath: $0 + "/Package.swift") } ?? false

var extraDeps: [Package.Dependency] = []
var appDeps: [Target.Dependency] = ["AgentIslandCore"]
var appSwiftSettings: [SwiftSetting] = [.swiftLanguageMode(.v5)]

if hasProAddon, let proPath {
    extraDeps.append(.package(path: proPath))
    appDeps.append(.product(name: "AgentIslandPro", package: "AgentIslandPro"))
    appSwiftSettings.append(.define("AGENT_ISLAND_PRO"))
}

let package = Package(
    name: "AgentIsland",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "AgentIslandCore", targets: ["AgentIslandCore"]),
        .executable(name: "AgentIsland", targets: ["AgentIsland"])
    ],
    dependencies: extraDeps,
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
            dependencies: appDeps,
            path: "Sources/AgentIsland",
            swiftSettings: appSwiftSettings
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
