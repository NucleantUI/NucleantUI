// swift-tools-version: 6.3

import PackageDescription
import Foundation

// A standalone app built on NucleantUI. The library is taken from the
// enclosing checkout; in your own project replace the path dependency with
//   .package(url: "https://github.com/NucleantUI/NucleantUI.git", .upToNextMinor(from: "0.1.0"))
//
// Its shaders are PySpirv `.py` files compiled to SPIR-V by PySpirv's build
// plugin, as `pyspirv.toml` lists them — PySpirv the sibling checkout under
// `NUCLEANT_LOCAL_DEV=1`, its release otherwise.
let localDev = ["1", "true", "yes"].contains(
    (ProcessInfo.processInfo.environment["NUCLEANT_LOCAL_DEV"] ?? "").lowercased()
)

let package = Package(
    name: "AnimatableShader",
    platforms: [.macOS(.v14), .iOS(.v17)],
    dependencies: [
        .package(path: "../.."),
        localDev
            ? .package(path: "../../../PySpirv")
            : .package(url: "https://github.com/NucleantUI/PySpirv.git", .upToNextMinor(from: "0.0.1")),
    ],
    targets: [
        .executableTarget(
            name: "AnimatableShader",
            dependencies: [.product(name: "NucleantUI", package: "NucleantUI")],
            plugins: [.plugin(name: "PySpirvBuildPlugin", package: "PySpirv")]
        ),
    ]
)
