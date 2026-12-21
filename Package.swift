// swift-tools-version: 5.9
import PackageDescription

let hotReload = Context.environment["INSTACLEAN_CHAT_HOT_RELOAD"] == "1"

let package = Package(
    name: "InstacleanChat",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/getsentry/sentry-cocoa", from: "9.37.1")
    ] + (hotReload ? [
        .package(url: "https://github.com/krzysztofzablocki/Inject.git", from: "1.5.2"),
        .package(url: "https://github.com/johnno1962/HotReloading.git", from: "5.1.0")
    ] : []),
    targets: [
        .executableTarget(
            name: "InstacleanChat",
            dependencies: [
                .product(name: "SentrySPM", package: "sentry-cocoa")
            ] + (hotReload ? [
                .product(name: "Inject", package: "Inject"),
                .product(name: "HotReloading", package: "HotReloading")
            ] : []),
            resources: [.process("Resources")],
            linkerSettings: [
                .linkedFramework("AVKit"),
                .unsafeFlags(["-Xlinker", "-interposable"], .when(configuration: .debug))
            ]
        )
    ]
)
