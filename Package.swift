// swift-tools-version: 6.3
import PackageDescription

let package = Package(
  name: "MagnetLinker",
  platforms: [.macOS("27.0")],
  products: [
    .library(name: "MagnetLinkerCore", targets: ["MagnetLinkerCore"]),
    .executable(name: "MagnetLinker", targets: ["MagnetLinkerApp"]),
  ],
  targets: [
    .target(name: "MagnetLinkerCore"),
    .target(
      name: "MagnetLinkerAppModel",
      dependencies: ["MagnetLinkerCore"]
    ),
    .executableTarget(
      name: "MagnetLinkerApp",
      dependencies: ["MagnetLinkerCore", "MagnetLinkerAppModel"]
    ),
    .testTarget(
      name: "MagnetLinkerCoreTests",
      dependencies: ["MagnetLinkerCore"],
      path: "tests/MagnetLinkerCoreTests"
    ),
    .testTarget(
      name: "MagnetLinkerAppTests",
      dependencies: ["MagnetLinkerCore", "MagnetLinkerAppModel"],
      path: "tests/MagnetLinkerAppTests"
    ),
  ],
  swiftLanguageModes: [.v5]
)
