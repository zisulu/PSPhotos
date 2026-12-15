// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PSPhotos",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "PSPhotos", targets: ["PSPhotos"]),
        .library(name: "PSAVMedia", targets: ["PSAVMedia"]),
    ],
    targets: [
        .target(
            name: "PSAVMedia",
            path: "PSPhotos",
            sources: ["AVMedia"],
            publicHeadersPath: "SPM/AVMedia",
            cSettings: [.headerSearchPath(".")],
            linkerSettings: [
                .linkedFramework("AVFoundation"),
                .linkedFramework("MediaPlayer"),
                .linkedFramework("AVKit"),
            ]
        ),
        .target(
            name: "PSPhotos",
            dependencies: ["PSAVMedia"],
            path: "PSPhotos",
            sources: ["Photos"],
            publicHeadersPath: "Photos",
            cSettings: [.headerSearchPath(".")],
            linkerSettings: [
                .linkedFramework("Photos"),
                .linkedFramework("UniformTypeIdentifiers"),
            ]
        ),
    ]
)
