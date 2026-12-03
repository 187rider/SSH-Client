// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "SSHClient",
    platforms: [
        .macOS(.v15)
    ],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", from: "1.21.0"),
        .package(url: "https://github.com/orlandos-nl/Citadel", from: "0.9.0"),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.81.0"),
        .package(url: "https://github.com/apple/swift-crypto.git", from: "3.15.1"),
        .package(path: "Vendor/swift-nio-ssh"),
    ],
    targets: [
        .executableTarget(
            name: "SSHClient",
            dependencies: [
                .product(name: "SwiftTerm", package: "SwiftTerm"),
                .product(name: "Citadel", package: "Citadel"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "Crypto", package: "swift-crypto"),
                .product(name: "_CryptoExtras", package: "swift-crypto"),
                .product(name: "NIOSSH", package: "swift-nio-ssh"),
            ],
            path: "Sources/SSHClient"
        ),
    ]
)
