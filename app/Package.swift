// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Sealdrive",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "Sealdrive",
            path: "Sources/Sealdrive",
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
    ]
)
