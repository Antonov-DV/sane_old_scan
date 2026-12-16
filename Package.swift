// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SaneOldScan",
    platforms: [
        .macOS(.v14)
    ],
    targets: [
        // C-обёртка над libsane (Homebrew sane-backends).
        // Заголовок sane/sane.h вендоризован (public domain), сам sane.h
        // подключается во время выполнения из /opt/homebrew/lib.
        .target(
            name: "CSane",
            linkerSettings: [
                .unsafeFlags(["-L/opt/homebrew/lib"]),
                .linkedLibrary("sane.1")
            ]
        ),
        .executableTarget(
            name: "SaneOldScan",
            dependencies: ["CSane"]
        )
    ]
)
