// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "poetics-swift",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "poetics-swift", targets: ["poetics-swift"]),
    ],
    dependencies: [
        // Exact: hashes are taken over swift-syntax's trees, so another version could change them for unchanged code.
        // When raising it, compare the hashes of a real project and raise `Adapter.rules` if any moved.
        .package(url: "https://github.com/swiftlang/swift-syntax", exact: "604.0.0"),
    ],
    targets: [
        .target(
            name: "PoeticsSwiftCore",
            dependencies: [
                .product(name: "SwiftParser", package: "swift-syntax"),
                .product(name: "SwiftSyntax", package: "swift-syntax"),
            ]
        ),
        .executableTarget(name: "poetics-swift", dependencies: ["PoeticsSwiftCore"]),
        .testTarget(name: "PoeticsSwiftCoreTests", dependencies: ["PoeticsSwiftCore"], resources: [.copy("Fixtures")]),
    ],
    swiftLanguageModes: [.v5]
)
