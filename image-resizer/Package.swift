// swift-tools-version: 6.0
// The program of the "Image resizer" package: a panel in the details pane for the selected
// pictures, with sliders for the size and the quality, the new size and file size as they move,
// and a button that saves a copy. build.sh builds it. The arithmetic is a library of its own so
// the tests (swift test) reach it.
import PackageDescription

let package = Package(
    name: "image-resizer",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "ResizerCore", path: "Sources/ResizerCore"),
        .executableTarget(name: "image-resizer", dependencies: ["ResizerCore"], path: "Sources/image-resizer"),
        .testTarget(name: "ResizerCoreTests", dependencies: ["ResizerCore"], path: "Tests/ResizerCoreTests"),
    ],
    swiftLanguageModes: [.v5]
)
