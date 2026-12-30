// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CursorAI",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "CursorAI", targets: ["CursorAI"])
    ],
    targets: [
        .executableTarget(
            name: "CursorAI",
            path: "Sources/CursorAI",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("Carbon")
            ]
        )
    ],
    swiftLanguageModes: [.v5]
)
