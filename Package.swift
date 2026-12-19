// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Menuschool",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Menuschool", targets: ["MenuschoolApp"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.11.0")
    ],
    targets: [
        .executableTarget(
            name: "MenuschoolApp",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"
                ], .when(platforms: [.macOS]))
            ]
        )
    ]
)
