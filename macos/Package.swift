// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "BscPyLGTv",
    platforms: [
        .macOS(.v13)
    ],
    targets: [
        .executableTarget(
            name: "BscPyLGTv",
            path: "Sources/BscPyLGTv"
        )
    ]
)
