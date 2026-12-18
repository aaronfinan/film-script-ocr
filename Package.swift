// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "FilmScriptOCR",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ScriptCore", targets: ["ScriptCore"]),
        .executable(name: "scriptocr", targets: ["scriptocr"]),
        .executable(name: "FilmScriptOCR", targets: ["FilmScriptOCR"]),
    ],
    targets: [
        .target(name: "ScriptCore"),
        .executableTarget(name: "scriptocr", dependencies: ["ScriptCore"]),
        .executableTarget(name: "FilmScriptOCR", dependencies: ["ScriptCore"]),
        .testTarget(name: "ScriptCoreTests", dependencies: ["ScriptCore"]),
    ]
)
