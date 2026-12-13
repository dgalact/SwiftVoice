// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "SwiftVoice",
    platforms: [.macOS("27.0")],
    products: [
        .executable(name: "SwiftVoice", targets: ["SwiftVoice"])
    ],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.7", traits: [])
    ],
    targets: [
        .executableTarget(
            name: "SwiftVoice",
            dependencies: [
                .product(name: "FluidAudio", package: "FluidAudio")
            ],
            path: "Sources/SwiftVoice",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("FoundationModels"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("Translation")
            ]
        )
    ]
)
