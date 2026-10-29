// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Trame",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(name: "Trame", path: "Sources/Trame")
    ]
)
