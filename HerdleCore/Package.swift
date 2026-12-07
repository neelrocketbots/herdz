// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "HerdleCore",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "HerdleCore", targets: ["HerdleCore"]),
        .library(name: "HerdleSSH", targets: ["HerdleSSH"]),
    ],
    dependencies: [
        .package(url: "https://github.com/orlandos-nl/Citadel.git", exact: "0.12.1"),
        .package(url: "https://github.com/Wellz26/swift-nio-ssh.git", "0.3.4"..<"0.4.0"),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.81.0"),
    ],
    targets: [
        .target(name: "HerdleCore"),
        .target(
            name: "HerdleSSH",
            dependencies: [
                "HerdleCore",
                .product(name: "Citadel", package: "Citadel"),
                .product(name: "NIOSSH", package: "swift-nio-ssh"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
            ]
        ),
        .testTarget(name: "HerdleCoreTests", dependencies: ["HerdleCore"], resources: [.copy("Fixtures")]),
        .testTarget(
            name: "HerdleSSHTests",
            dependencies: [
                "HerdleSSH",
                .product(name: "Citadel", package: "Citadel"),
                .product(name: "NIOCore", package: "swift-nio"),
            ]
        ),
        .testTarget(name: "HerdleIntegrationTests", dependencies: ["HerdleCore"]),
    ]
)
