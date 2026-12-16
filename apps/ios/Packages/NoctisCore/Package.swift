// swift-tools-version: 6.0
import PackageDescription

// NoctisCore holds everything about NOCTIS that has no screen: the encrypted link to the bridge, the app's state and
// its offline queue, weather, and sample data for demo mode. It depends on no one: Apple's CryptoKit and
// Foundation only. The app target (../../NOCTIS) adds the screens, Firebase and the Keychain.
let package = Package(
    name: "NoctisCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "NoctisCore", targets: ["NoctisCore"]),
    ],
    targets: [
        .target(name: "NoctisCore"),
        .testTarget(
            name: "NoctisCoreTests",
            dependencies: ["NoctisCore"],
            resources: [.copy("Resources")]
        ),
    ]
)
