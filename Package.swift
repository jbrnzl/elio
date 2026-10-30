// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Trame",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.7.0")
    ],
    targets: [
        .executableTarget(
            name: "Trame",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/Trame",
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        )
    ]
)
