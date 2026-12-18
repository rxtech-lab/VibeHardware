// swift-tools-version: 6.0
import PackageDescription

let core = "VibeHardwareCore"
let modules = [core, "VibeHardwareSimulator", "VibeHardwareRenderer", "VibeHardwareConnection",
               "VibeHardwareAgent", "VibeHardwareExport"]
let package = Package(
    name: "VibeHardwareKit",
    platforms: [.macOS(.v15), .iOS(.v18), .visionOS("26.0")],
    products: modules.map { .library(name: $0, targets: [$0]) },
    targets: modules.map { name in
        .target(name: name, dependencies: name == core ? [] : [.target(name: core)] +
            (name == "VibeHardwareAgent" ? [.target(name: "VibeHardwareExport")] : []))
    } + [
        .testTarget(name: "VibeHardwareKitTests", dependencies: modules.map { .target(name: $0) })
    ],
    swiftLanguageModes: [.v5]
)
