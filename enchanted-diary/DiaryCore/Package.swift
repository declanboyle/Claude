// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "DiaryCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "DiaryCore", targets: ["DiaryCore"])],
    targets: [
        .target(name: "DiaryCore", resources: [.copy("Resources/Hands")]),
        .testTarget(name: "DiaryCoreTests", dependencies: ["DiaryCore"]),
    ]
)
