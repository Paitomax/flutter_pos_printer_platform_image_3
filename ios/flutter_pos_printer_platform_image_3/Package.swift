// swift-tools-version: 5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "flutter_pos_printer_platform_image_3",
    platforms: [
        .iOS("13.0")
    ],
    products: [
        .library(name: "flutter-pos-printer-platform-image-3", targets: ["flutter_pos_printer_platform_image_3"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework")
    ],
    targets: [
        .target(
            name: "flutter_pos_printer_platform_image_3",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework")
            ],
            resources: [
                .process("PrivacyInfo.xcprivacy")
            ],
            cSettings: [
                .headerSearchPath("include/flutter_pos_printer_platform_image_3")
            ],
            linkerSettings: [
                .linkedFramework("CoreBluetooth")
            ]
        )
    ]
)
