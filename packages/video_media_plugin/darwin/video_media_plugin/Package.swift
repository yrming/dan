// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "video_media_plugin",
    platforms: [
        .iOS("16.0"),
        .macOS("13.0")
    ],
    products: [
        .library(
            name: "video-media-plugin",
            targets: ["video_media_plugin"]
        )
    ],
    dependencies: [],
    targets: [
        .target(
            name: "video_media_plugin",
            dependencies: []
        )
    ]
)
