// swift-tools-version: 5.10
// RaySignKit for the tests on Linux. Used only by Scripts/linux-tests/run.sh, on a copy.
import PackageDescription

let package = Package(
    name: "RaySignKit",
    targets: [
        .target(name: "OpenSSL", linkerSettings: [.linkedLibrary("ssl"), .linkedLibrary("crypto"), .linkedLibrary("m")]),
        .target(name: "CMinizip", cSettings: [.define("NOCRYPT"), .define("NOUNCRYPT")], linkerSettings: [.linkedLibrary("z")]),
        .target(
            name: "CSigner", dependencies: ["OpenSSL"], exclude: ["zsign/LICENSE", "zsign/README.md"],
            cxxSettings: [.headerSearchPath("zsign"), .headerSearchPath("zsign/common")]
        ),
        .target(name: "CryptoKit", dependencies: ["OpenSSL"]),
        .target(name: "Security"),
        .target(name: "RaySignKit", dependencies: ["CMinizip", "CSigner", "CryptoKit", "Security"]),
        .testTarget(name: "RaySignKitTests", dependencies: ["RaySignKit"]),
        // Stands in for codesign when the sample app is made.
        .executableTarget(name: "sign-sample", dependencies: ["CSigner"])
    ],
    cxxLanguageStandard: .cxx17
)
