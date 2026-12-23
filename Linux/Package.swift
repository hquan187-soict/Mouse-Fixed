// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MouseFixedLinux",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: "../Packages/MouseCore")
    ],
    targets: [
        .target(name: "MouseLinux", dependencies: ["MouseCore"]),
        .testTarget(name: "MouseLinuxTests", dependencies: ["MouseLinux", "MouseCore"]),
    ]
)

// The logic above can be tested on a Mac. This needs the headers of the Linux kernel.
#if os(Linux)
    package.targets += [
        .target(name: "CInput"),
        .executableTarget(name: "mouse-fixed-service", dependencies: ["MouseLinux", "CInput"]),
    ]
#endif
