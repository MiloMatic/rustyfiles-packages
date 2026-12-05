// swift-tools-version: 6.0
// The program of the "3D Mesh repair" package: rustyfiles runs it from the details pane's
// "Mesh check" section for one STL or 3MF file, to report what is wrong with the mesh and to
// repair it. marketplace/build.sh builds it. MeshKit is the analysis and repair engine.
import PackageDescription

let package = Package(
    name: "mesh-repair",
    platforms: [.macOS(.v15)],
    targets: [
        // the engine walks millions of triangles by index; without the checks it is several times faster
        .target(name: "MeshKit", path: "Sources/MeshKit", swiftSettings: [.unsafeFlags(["-Ounchecked"])]),
        .executableTarget(name: "mesh-repair", dependencies: ["MeshKit"], path: "Sources/mesh-repair"),
        .testTarget(name: "MeshRepairTests", dependencies: ["MeshKit"], path: "Tests/MeshRepairTests"),
    ],
    swiftLanguageModes: [.v5]
)
