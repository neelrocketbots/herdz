// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "HerdzCore",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "HerdzCore", targets: ["HerdzCore"]),
        .library(name: "HerdzSSH", targets: ["HerdzSSH"]),
    ],
    dependencies: [
        .package(url: "https://github.com/orlandos-nl/Citadel.git", exact: "0.12.1"),
        .package(url: "https://github.com/Wellz26/swift-nio-ssh.git", "0.3.4"..<"0.4.0"),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.81.0"),
    ],
    targets: [
        .target(name: "HerdzCore"),
        .target(
            name: "HerdzSSH",
            dependencies: [
                "HerdzCore",
                .product(name: "Citadel", package: "Citadel"),
                .product(name: "NIOSSH", package: "swift-nio-ssh"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
            ]
        ),
        .testTarget(name: "HerdzCoreTests", dependencies: ["HerdzCore"], resources: [.copy("Fixtures")]),
        .testTarget(
            name: "HerdzSSHTests",
            dependencies: [
                "HerdzCore",
                "HerdzSSH",
                .product(name: "Citadel", package: "Citadel"),
                .product(name: "NIOCore", package: "swift-nio"),
            ]
        ),
        .testTarget(name: "HerdzIntegrationTests", dependencies: ["HerdzCore"]),
    ]
)
