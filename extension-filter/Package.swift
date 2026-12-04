// swift-tools-version: 5.9
// The program of the "Extension filter" package: it keeps running while rustyfiles uses the
// filter and speaks JSON lines on stdin/stdout. marketplace/build.sh builds it.
import PackageDescription

let package = Package(
    name: "extension-filter",
    platforms: [.macOS(.v13)],
    targets: [.executableTarget(name: "extension-filter", path: "Sources/extension-filter")]
)
