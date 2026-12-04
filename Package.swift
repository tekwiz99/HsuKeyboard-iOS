// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "HsuKeyboard",
    platforms: [
        .iOS(.v17),
    ],
    products: [
        .library(
            name: "HsuKeyboard",
            targets: ["HsuKeyboard"]
        ),
        .library(
            name: "HsuKeyboardExt",
            targets: ["HsuKeyboardExt"]
        ),
    ],
    targets: [
        .target(name: "HsuKeyboard"),
        .target(
            name: "CChineseIMELM",
            path: "Sources/CChineseIMELM",
            publicHeadersPath: "include",
            linkerSettings: [
                .unsafeFlags([
                    // xtool evaluates linker flags from xtool/.xtool-tmp,
                    // while target sources remain at the package root.
                    "-L../../Sources/CChineseIMELM/lib",
                    "-lchinese_ime_lm_ffi",
                ], .when(platforms: [.iOS])),
            ]
        ),
        .target(
            name: "HsuKeyboardExt",
            dependencies: ["CChineseIMELM"],
            resources: [
                .process("hsu-dict.json"),
                .process("Resources/sentence-model.safetensors"),
            ]
        ),
    ]
)
