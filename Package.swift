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
        // QA suite: runs the real app code on an iOS Simulator (see .github/workflows/qa.yml).
        .testTarget(
            name: "DeviceLabTests",
            dependencies: ["DeviceLab"],
            path: "Tests/DeviceLabTests"
        ),
    ],
    swiftLanguageModes: [.v5]
)
