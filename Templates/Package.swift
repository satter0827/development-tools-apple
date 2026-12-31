// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "ExampleCore",
  platforms: [.iOS(.v18), .macOS(.v15)],
  products: [.library(name: "ExampleCore", targets: ["ExampleCore"])],
  targets: [
    .target(name: "ExampleCore"),
    .testTarget(name: "ExampleCoreTests", dependencies: ["ExampleCore"]),
  ]
)
