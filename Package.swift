// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Mino",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Mino", targets: ["Mino"])],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle.git", exact: "2.11.1")
    ],
    targets: [
        .executableTarget(
            name: "Mino",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        )
    ]
)
