// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AWorthyDesktop",
    platforms: [.macOS("27.2")],
    products: [
        .executable(name: "AWorthyDesktop", targets: ["AWorthyDesktop"]),
        .executable(name: "AWorthyWidget", targets: ["AWorthyWidget"]),
    ],
    targets: [
        .target(name: "DesktopCore"),
        .target(name: "DesktopIntegrations", dependencies: ["DesktopCore"]),
        .target(name: "DesktopFeatures", dependencies: ["DesktopCore"]),
        .target(name: "DesktopPresentation", dependencies: ["DesktopCore"]),
        .executableTarget(
            name: "AWorthyDesktop",
            dependencies: ["DesktopCore", "DesktopIntegrations", "DesktopFeatures", "DesktopPresentation"]
        ),
        .executableTarget(
            name: "AWorthyWidget",
            dependencies: ["DesktopCore", "DesktopPresentation"],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-application_extension"])]
        ),
        .testTarget(name: "DesktopCoreTests", dependencies: ["DesktopCore"], path: "tests/DesktopCoreTests"),
        .testTarget(name: "DesktopIntegrationsTests", dependencies: ["DesktopCore", "DesktopIntegrations"], path: "tests/DesktopIntegrationsTests"),
        .testTarget(name: "DesktopFeaturesTests", dependencies: ["DesktopCore", "DesktopFeatures"], path: "tests/DesktopFeaturesTests"),
    ]
)
