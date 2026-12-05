// swift-tools-version: 6.0
// The program of the "Video encoder" package: rustyfiles runs it from the details pane's
// "Encode video" section with a preset and the selected videos. marketplace/build.sh builds it.
// The presets and their arithmetic are a library of their own so the tests (swift test) reach them.
import PackageDescription

let package = Package(
    name: "video-encoder",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "EncoderCore", path: "Sources/EncoderCore"),
        .executableTarget(name: "video-encoder", dependencies: ["EncoderCore"], path: "Sources/video-encoder"),
        .testTarget(name: "EncoderCoreTests", dependencies: ["EncoderCore"], path: "Tests/EncoderCoreTests"),
    ],
    swiftLanguageModes: [.v5]
)
