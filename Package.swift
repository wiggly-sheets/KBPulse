// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "KBPulse",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "KBPulse", targets: ["KBPulse"]),
        // Product name differs from the installed binary name ("kbpulse"):
        // product names "KBPulse" and "kbpulse" collide on the default
        // case-insensitive APFS volume (same intermediates and output file).
        // Bundle assembly renames the binary into Contents/Helpers.
        .executable(name: "KBPulseCLI", targets: ["KBPulseCLI"]),
    ],
    targets: [
        // Objective-C engine (animator, haptics, pulse manager). Headers sit
        // next to the sources, so the public header path is the target root.
        .target(
            name: "KBPulseEngine",
            path: "KBPulse",
            publicHeadersPath: "."
        ),
        .executableTarget(
            name: "KBPulse",
            dependencies: ["KBPulseEngine"],
            path: "KBPulseApp",
            exclude: ["Assets.xcassets", "AppIcon.icon", "Info.plist"]
        ),
        // The CLI compiles the same shared Swift files as the app. They stay
        // in KBPulseApp/ and reach this target through symlinks, so there is
        // exactly one copy of each file.
        .executableTarget(
            name: "KBPulseCLI",
            dependencies: ["KBPulseEngine"],
            path: "KBPulseCLI",
            // The shared files reach this target as symlinks in a subfolder.
            // Symlinks in the target root make SPM follow them into
            // KBPulseApp/ and compile the whole app; the subfolder plus this
            // explicit list keeps the CLI to its own files.
            sources: [
                "main.swift",
                "Shared/Theme.swift",
                "Shared/ThemeTimeline.swift",
                "Shared/ThemeStore.swift",
                "Shared/ThemeLibrary.swift",
                "Shared/CLICommand.swift",
                "Shared/LEDEffects.swift",
            ]
        ),
        .testTarget(
            name: "KBPulseAppTests",
            dependencies: ["KBPulse"],
            path: "KBPulseAppTests"
        ),
    ],
    swiftLanguageModes: [.v5]
)