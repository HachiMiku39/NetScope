// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NetScope",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "NetScope", targets: ["NetScope"])],
    targets: [
        .target(name: "NetScopeCore", linkerSettings: [.linkedFramework("CoreWLAN"), .linkedFramework("Network"), .linkedFramework("Security")]),
        .executableTarget(name: "NetScope", dependencies: ["NetScopeCore"]),
        .testTarget(name: "NetScopeCoreTests", dependencies: ["NetScopeCore"])
    ],
    swiftLanguageModes: [.v5]
)
