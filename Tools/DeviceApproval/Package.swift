// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "DeviceApproval",
  platforms: [.macOS(.v15)],
  products: [.executable(name: "approve-device", targets: ["DeviceApproval"])],
  targets: [
    .executableTarget(name: "DeviceApproval"),
    .testTarget(name: "DeviceApprovalTests", dependencies: ["DeviceApproval"]),
  ]
)
