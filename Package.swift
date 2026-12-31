// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "DevelopmentToolsApple",
  platforms: [.macOS(.v15)],
  products: [.executable(name: "apple-tools", targets: ["DevelopmentTools"])],
  targets: [
    .executableTarget(name: "DevelopmentTools"),
    .testTarget(name: "DevelopmentToolsTests", dependencies: ["DevelopmentTools"]),
  ]
)
