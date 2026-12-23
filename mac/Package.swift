// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Nabiz",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "NabizCore", targets: ["NabizCore"]),
        .executable(name: "Nabiz", targets: ["Nabiz"]),
    ],
    targets: [
        // QuickShare/proto: kaynak .proto dosyalari (Apache-2.0, yalniz basvuru; kod elle yazilmis kodlayicidir).
        .target(name: "NabizCore", exclude: ["QuickShare/proto"]),
        .executableTarget(
            name: "Nabiz",
            dependencies: ["NabizCore"],
            exclude: ["Info.plist"],
            // SPM calistirilabilir paketi .app degildir: Info.plist ikiliye gomulur (LSUIElement vb.).
            linkerSettings: [.unsafeFlags([
                "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                "-Xlinker", "__info_plist", "-Xlinker", "Sources/Nabiz/Info.plist",
            ])]
        ),
        .testTarget(name: "NabizCoreTests", dependencies: ["NabizCore"]),
    ]
)
