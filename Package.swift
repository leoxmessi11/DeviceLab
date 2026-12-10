// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "DeviceLab",
    platforms: [
        .iOS(.v17),
    ],
    products: [
        // An xtool project should contain exactly one library product,
        // representing the main app.
        .library(
            name: "DeviceLab",
            targets: ["DeviceLab"]
        ),
    ],
    targets: [
        .target(
            name: "DeviceLab",
            resources: [
                .copy("Resources/PrivacyInfo.xcprivacy"),
            ]
        ),
    ],
    swiftLanguageModes: [.v5]
)
