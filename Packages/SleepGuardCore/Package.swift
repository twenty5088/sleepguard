// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SleepGuardCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "SleepGuardCore", targets: ["SleepGuardCore"]),
        .library(name: "SleepGuardFakes", targets: ["SleepGuardFakes"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-crypto.git", "3.0.0"..<"4.0.0"),
    ],
    targets: [
        .target(name: "SleepGuardCore", dependencies: [
            .product(name: "Crypto", package: "swift-crypto"),
            .product(name: "_CryptoExtras", package: "swift-crypto"),
        ]),
        // 只給單元測試與 UI 測試模式使用的假裝置，與正式實作分開。
        .target(name: "SleepGuardFakes", dependencies: ["SleepGuardCore"]),
        .testTarget(name: "SleepGuardCoreTests", dependencies: ["SleepGuardCore", "SleepGuardFakes"]),
    ],
    swiftLanguageModes: [.v6]
)
