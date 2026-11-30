// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "TouchBarWave",
    platforms: [.macOS("14.4")],
    targets: [
        // Thin Objective-C shim over the private Touch Bar APIs (NSTouchBar system modal + DFRFoundation).
        .target(name: "TouchBarPrivate"),
        .executableTarget(
            name: "TouchBarWave",
            dependencies: ["TouchBarPrivate"]
        ),
    ]
)
