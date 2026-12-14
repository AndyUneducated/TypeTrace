// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TypeTraceKit",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TypeTraceKit", targets: ["TypeTraceKit"])
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0")
    ],
    targets: [
        .target(
            name: "TypeTraceKit",
            dependencies: [.product(name: "GRDB", package: "GRDB.swift")]
        ),
        .testTarget(
            name: "TypeTraceKitTests",
            dependencies: ["TypeTraceKit"]
        ),
    ]
)
