// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Undertone",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Undertone", targets: ["Undertone"]),
    ],
    dependencies: [
        // Parakeet TDT on Core ML (Neural Engine). The `Diarizer` trait adds the voices model to ASR and VAD: no TTS, no NeMo text engine.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.7", traits: ["Diarizer"]),
    ],
    targets: [
        // Pure logic, no AppKit and no audio: the fn gesture, the vocabulary, the history, the level meter, the text that is inserted.
        .target(name: "UndertoneCore"),
        .executableTarget(
            name: "Undertone",
            dependencies: [
                "UndertoneCore",
                .product(name: "FluidAudio", package: "FluidAudio"),
            ],
            resources: [.process("Resources/Localizable.xcstrings")]
        ),
        .testTarget(name: "UndertoneCoreTests", dependencies: ["UndertoneCore"]),
    ]
)
