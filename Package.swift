// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SwiftCoAP",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
        .visionOS(.v1),
        .tvOS(.v17),
        .watchOS(.v10)
    ],
    products: [
        .library(name: "SwiftCoAP", targets: ["SwiftCoAP"])
    ],
    dependencies: [
        .package(url: "https://github.com/robbiehanson/CocoaAsyncSocket", from: "7.6.5")
    ],
    targets: [
        .target(
            name: "SwiftCoAP",
            dependencies: [
                .product(name: "CocoaAsyncSocket", package: "CocoaAsyncSocket")
            ],
            path: "Sources/SwiftCoAP"
        ),
        .testTarget(
            name: "SwiftCoAPTests",
            dependencies: ["SwiftCoAP"],
            path: "Tests/SwiftCoAPTests"
        )
    ]
)
