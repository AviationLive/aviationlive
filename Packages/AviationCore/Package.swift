// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AviationCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "AviationCore", targets: ["AviationCore"])],
    targets: [
        .target(name: "AviationCore"),
        .testTarget(name: "AviationCoreTests", dependencies: ["AviationCore"]),
    ]
)
