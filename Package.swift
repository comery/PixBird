// swift-tools-version: 6.0
import Foundation
import PackageDescription

let packageDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let librawRoot = "\(packageDirectory)/Vendor/libraw"

let package = Package(
    name: "PixBird",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "PixBird", targets: ["PixBird"])
    ],
    targets: [
        .target(
            name: "LibRawBridge",
            path: "Sources/LibRawBridge",
            publicHeadersPath: "include",
            cxxSettings: [
                .unsafeFlags(["-I\(librawRoot)/include"])
            ],
            linkerSettings: [
                .unsafeFlags(["-L\(librawRoot)/lib"]),
                .linkedLibrary("raw"),
                .linkedLibrary("z")
            ]
        ),
        .executableTarget(
            name: "PixBird",
            dependencies: ["LibRawBridge"],
            path: "Sources/PixBird",
            resources: [
                .copy("Resources/NeuralDenoiser.mlmodelc"),
                .copy("Resources/NeuralDenoiserMax.mlmodelc"),
                .copy("Resources/NeuralDenoiserPro.mlmodelc"),
                .copy("Resources/BayerDenoiser.mlmodelc")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
