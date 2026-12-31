// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ChordyG3n",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "GuitarCore"),
        .executableTarget(name: "ChordyG3n", dependencies: ["GuitarCore"]),
        .testTarget(name: "GuitarTests", dependencies: ["GuitarCore", "ChordyG3n"]),
    ]
)
