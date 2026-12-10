// swift-tools-version: 5.9

import PackageDescription

// A small Linux program that runs DeviceLab's real-browser code (the same source files the app uses)
// against a genuine browser: Chrome on a real Android system, or Chrome on the test machine.
// The workflow .github/workflows/android.yml copies the shared files into Sources/AndroidLab/Shared.
let package = Package(
    name: "AndroidLab",
    targets: [
        .executableTarget(name: "AndroidLab", path: "Sources/AndroidLab"),
    ]
)
