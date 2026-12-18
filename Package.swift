// swift-tools-version: 5.10
import PackageDescription

let package = Package(
  name: "Reel", platforms: [.macOS("15.0")],
  targets: [
    .executableTarget(name: "ReelDraw", linkerSettings: [.linkedFramework("JavaScriptCore")]),
    .executableTarget(name: "Reel"),
    .testTarget(name: "ReelTests", dependencies: ["Reel"]),
  ])
