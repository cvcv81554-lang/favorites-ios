// swift-tools-version:6.2
import PackageDescription

// EarKit: سماع الكلام على الجهاز (Parakeet v3 عن طريق FluidAudio، Apache-2.0؛ النموذج CC-BY-4.0 من NVIDIA).
// الباقي من FluidAudio (كلام الآلة، تمييز المتكلمين) ما ينبني معنا: traits فاضية.
let package = Package(
    name: "EarKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "EarKit", targets: ["EarKit"])],
    dependencies: [.package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: [])],
    targets: [
        .target(name: "EarKit", dependencies: [.product(name: "FluidAudio", package: "FluidAudio")]),
        .executableTarget(name: "eartry", dependencies: ["EarKit"]),
    ]
)
