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
            name: "HsuKeyboardExt",
            resources: [
                .process("hsu-dict.json"),
                .process("Resources/hsu-phrase-lm.json"),
                .process("Resources/key-click-soft.wav"),
                .process("Resources/key-click-medium.wav"),
                .process("Resources/key-click-loud.wav"),
                .process("Resources/key-click-maximum.wav"),
            ]
        ),
    ]
)
