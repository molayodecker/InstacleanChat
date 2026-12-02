// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "InstacleanChat",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "InstacleanChat",
            resources: [.process("Resources")]
        )
    ]
)
