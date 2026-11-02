// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Elio",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.7.0")
    ],
    targets: [
        .executableTarget(
            name: "Elio",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/Elio",
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "ElioTests", dependencies: ["Elio"], path: "Tests/ElioTests", exclude: ["Fixtures"])
    ]
)
