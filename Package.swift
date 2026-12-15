// swift-tools-version:5.9
import Foundation
import PackageDescription

let hasVault = FileManager.default.fileExists(
    atPath: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Vault/Package.swift").path
)

let package = Package(
    name: "Raymarch",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "raymarch", targets: ["Raymarch"]),
    ],
    dependencies: hasVault ? [
        // The password manager, a git submodule: git submodule update --init
        .package(path: "Vault"),
    ] : [],
    targets: [
        // Release builds optimize across the two modules, so the app's calls into the core are inlined
        // and its generics specialized as if they were one.
        .target(name: "RayLua"),
        .target(name: "RaymarchCore", dependencies: ["RayLua"], swiftSettings: [
            .unsafeFlags(["-cross-module-optimization"], .when(configuration: .release)),
        ]),
        .executableTarget(
            name: "Raymarch",
            dependencies: ["RaymarchCore"] + (hasVault ? [.product(name: "VaultKit", package: "Vault")] : []),
            swiftSettings: [
                .unsafeFlags(["-cross-module-optimization"], .when(configuration: .release)),
            ]
        ),
        .testTarget(name: "RaymarchCoreTests", dependencies: ["RaymarchCore"]),
    ] + (hasVault ? [
        .testTarget(name: "RaymarchSecurityTests", dependencies: ["Raymarch", "RaymarchCore", .product(name: "VaultKit", package: "Vault")]),
    ] : [])
)
