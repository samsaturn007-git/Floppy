// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "Floppy", platforms: [.macOS("26.2")],
  products: [
    .executable(name: "Floppy", targets: ["Floppy"]),
    .executable(name: "floppy-recover", targets: ["Recovery"]),
    .executable(name: "floppy-agent", targets: ["Agent"]),
    .executable(name: "floppy-studio", targets: ["Studio"]),
    .executable(name: "Checks", targets: ["Checks"]),
  ],
  targets: [
    .target(name: "Core"),
    .target(name: "ReleaseRead", dependencies: ["Core"]),
    .executableTarget(
      name: "Floppy", dependencies: ["Core", "ReleaseRead"],
      resources: [.process("Resources")]),
    .executableTarget(name: "Recovery", dependencies: ["Core"]),
    .executableTarget(name: "Agent", dependencies: ["Core"]),
    .executableTarget(name: "Studio", dependencies: ["Core"]),
    .executableTarget(name: "Checks", dependencies: ["Core", "ReleaseRead"]),
  ], swiftLanguageModes: [.v5])
