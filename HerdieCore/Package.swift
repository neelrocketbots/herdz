// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "HerdieCore",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "HerdieCore", targets: ["HerdieCore"]),
        .library(name: "HerdieSSH", targets: ["HerdieSSH"]),
    ],
    dependencies: [
        .package(url: "https://github.com/orlandos-nl/Citadel.git", exact: "0.12.1"),
        .package(url: "https://github.com/Wellz26/swift-nio-ssh.git", "0.3.4"..<"0.4.0"),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.81.0"),
    ],
    targets: [
        .target(name: "HerdieCore"),
        .target(
            name: "HerdieSSH",
            dependencies: [
                "HerdieCore",
                .product(name: "Citadel", package: "Citadel"),
                .product(name: "NIOSSH", package: "swift-nio-ssh"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
            ]
        ),
        .testTarget(name: "HerdieCoreTests", dependencies: ["HerdieCore"], resources: [.copy("Fixtures")]),
        .testTarget(
            name: "HerdieSSHTests",
            dependencies: [
                "HerdieCore",
                "HerdieSSH",
                .product(name: "Citadel", package: "Citadel"),
                .product(name: "NIOCore", package: "swift-nio"),
            ]
        ),
        .testTarget(name: "HerdieIntegrationTests", dependencies: ["HerdieCore"]),
    ]
)
