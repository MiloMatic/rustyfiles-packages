// swift-tools-version: 5.9
// The program of the "Extension filter" package: it keeps running while rustyfiles uses the
// filter and speaks JSON lines on stdin/stdout. marketplace/build.sh builds it.
// The grouping is its own library so its tests (swift test) can reach it.
import PackageDescription

let package = Package(
    name: "extension-filter",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "ExtensionKinds", path: "Sources/ExtensionKinds"),
        .executableTarget(name: "extension-filter", dependencies: ["ExtensionKinds"], path: "Sources/extension-filter"),
        .testTarget(name: "ExtensionKindsTests", dependencies: ["ExtensionKinds"], path: "Tests/ExtensionKindsTests"),
    ]
)
