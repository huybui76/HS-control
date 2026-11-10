// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HSControl",
    defaultLocalization: "vi",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "HSControl", targets: ["HSControl"]),
        .library(name: "HSControlCore", targets: ["HSControlCore"])
    ],
    targets: [
        // Shim ObjC tối thiểu: chỉ để bắt NSException từ AVFAudio (Swift không bắt được).
        // Không chứa business logic, không thay thế AVAudioEngine.
        .target(
            name: "HSControlObjCShim",
            path: "Sources/HSControlObjCShim",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("AVFAudio"),
                .linkedFramework("Foundation")
            ]
        ),
        // Toàn bộ logic realtime (timecode, model, OSC, audio, MIDI) nằm ở đây.
        // Không import AppKit/SwiftUI để test được headless.
        .target(
            name: "HSControlCore",
            dependencies: ["HSControlObjCShim"],
            path: "Sources/HSControlCore"
        ),
        // UI + vòng đời app. Mọi thứ UI đều @MainActor.
        .executableTarget(
            name: "HSControl",
            dependencies: ["HSControlCore"],
            path: "Sources/HSControlApp",
            resources: [
                .process("Resources/Assets.xcassets"),
                .process("Resources/vi.lproj"),
                .process("Resources/en.lproj"),
                // Nguồn sự thật của chuỗi; .strings được sinh bởi Scripts/localize.sh.
                .copy("Resources/Localizable.xcstrings")
            ]
        ),
        .testTarget(
            name: "HSControlCoreTests",
            dependencies: ["HSControlCore"],
            path: "Tests/HSControlCoreTests"
        ),
        .testTarget(
            name: "HSControlAppTests",
            dependencies: ["HSControl"],
            path: "Tests/HSControlAppTests"
        )
    ]
)
