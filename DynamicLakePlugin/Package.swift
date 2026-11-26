// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "PayScopeDynamicLake", platforms: [.macOS(.v13)],
    products: [.executable(name: "payscope-dynamiclake", targets: ["PayScopeDynamicLake"])],
    targets: [.target(name: "ShiftCore"),
              .executableTarget(name: "PayScopeDynamicLake", dependencies: ["ShiftCore"], exclude: ["LocalShiftBridge.swift"]),
              .testTarget(name: "ShiftCoreTests", dependencies: ["ShiftCore"], exclude: ["LocalShiftBridge.swift"])])
