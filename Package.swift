// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Shmyg",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "ShmygCore"),
        .executableTarget(name: "Shmyg", dependencies: ["ShmygCore"]),
        .executableTarget(name: "ShmygCheck", dependencies: ["ShmygCore"]),
    ]
)
