// swift-tools-version: 6.0
// The program of the "Image converter" package: rustyfiles runs it from the details pane's
// "Convert image" section with a preset and the selected pictures. marketplace/build.sh builds it.
// The presets and their arithmetic are a library of their own so the tests (swift test) reach them.
import PackageDescription

let package = Package(
    name: "image-converter",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "ConverterCore", path: "Sources/ConverterCore"),
        .executableTarget(name: "image-converter", dependencies: ["ConverterCore"], path: "Sources/image-converter"),
        .testTarget(name: "ConverterCoreTests", dependencies: ["ConverterCore"], path: "Tests/ConverterCoreTests"),
    ],
    swiftLanguageModes: [.v5]
)
