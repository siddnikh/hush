// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "hush",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "hush", targets: ["hush"]),
        .executable(name: "HushBar", targets: ["HushBar"]),
    ],
    targets: [
        .target(name: "HushCore"),
        .executableTarget(name: "hush", dependencies: ["HushCore"]),
        .executableTarget(name: "HushBar", dependencies: ["HushCore"]),
    ]
)
