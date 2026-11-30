// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MacKeyToPhone",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "MacKeyToPhone",
            path: "Sources/MacKeyToPhone"
        )
    ]
)
