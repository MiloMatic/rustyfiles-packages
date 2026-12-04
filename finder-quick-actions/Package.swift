// swift-tools-version: 5.9
// The program of the "Finder Quick Actions" package: one command line tool with a subcommand
// per action. marketplace/build.sh builds it and puts it in bin/ beside package.json.
import PackageDescription

let package = Package(
    name: "quick-actions",
    // Vision's foreground mask (Remove Background) is macOS 14's
    platforms: [.macOS(.v14)],
    targets: [.executableTarget(name: "quick-actions", path: "Sources/quick-actions")]
)
