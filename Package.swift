// swift-tools-version: 5.10
// The app as a package, so xtool can build it on Windows. Xcode uses project.yml instead.
import PackageDescription

let package = Package(
    name: "RaySign",
    platforms: [.iOS(.v17)],
    products: [.library(name: "RaySign", targets: ["RaySign"])],
    dependencies: [.package(path: "RaySignKit")],
    targets: [
        // xtool copies the resources itself; see xtool.yml.
        .target(name: "RaySign", dependencies: ["RaySignKit"], path: "App", exclude: ["Info.plist", "Resources"])
    ]
)
