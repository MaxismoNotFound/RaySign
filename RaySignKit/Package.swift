// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "RaySignKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "RaySignKit", targets: ["RaySignKit"])
    ],
    dependencies: [
        .package(url: "https://github.com/krzyzanowskim/OpenSSL", exact: "3.6.5000")
    ],
    targets: [
        // zlib/minizip (zlib license). Reads and writes ZIP containers, including Zip64.
        .target(
            name: "CMinizip",
            cSettings: [.define("NOCRYPT"), .define("NOUNCRYPT")],
            linkerSettings: [.linkedLibrary("z")]
        ),
        // Mach-O signing core from Zsign (MIT) behind a small, memory-safe C interface.
        .target(
            name: "CSigner",
            dependencies: [.product(name: "OpenSSL", package: "OpenSSL")],
            exclude: ["zsign/LICENSE", "zsign/README.md"],
            cxxSettings: [
                .headerSearchPath("zsign"),
                .headerSearchPath("zsign/common")
            ]
        ),
        .target(
            name: "RaySignKit",
            dependencies: ["CMinizip", "CSigner"]
        ),
        .testTarget(
            name: "RaySignKitTests",
            dependencies: ["RaySignKit"]
        )
    ],
    cxxLanguageStandard: .cxx17
)
