// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SyncMapper",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "SyncMapper", path: "Sources/SyncMapper")
    ]
)
