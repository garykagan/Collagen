// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CollagenKinetics",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "CollagenKinetics", targets: ["CollagenKinetics"]),
    ],
    targets: [
        .target(name: "CollagenKinetics"),
        .testTarget(name: "CollagenKineticsTests", dependencies: ["CollagenKinetics"]),
    ]
)
