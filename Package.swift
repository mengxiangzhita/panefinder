// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PaneFinder",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "PaneFinder", targets: ["PaneFinder"])
    ],
    targets: [
        .executableTarget(
            name: "PaneFinder",
            path: "Sources/PaneFinder",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("PDFKit"),
                .linkedFramework("QuickLookUI"),
                .linkedFramework("QuickLookThumbnailing"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        )
    ]
)
