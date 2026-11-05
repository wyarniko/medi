// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Medi",
    platforms: [.macOS(.v13)],
    targets: [
        // Thin C shim that loads the private MultitouchSupport.framework at runtime (dlopen/dlsym).
        .target(name: "CMultitouch", path: "Sources/CMultitouch"),
        // Pure gesture logic, no AppKit — unit tested.
        .target(name: "MediCore", path: "Sources/MediCore"),
        .executableTarget(
            name: "Medi",
            dependencies: ["CMultitouch", "MediCore"],
            path: "Sources/Medi",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("IOKit"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("ApplicationServices"),
            ]
        ),
        .testTarget(name: "MediCoreTests", dependencies: ["MediCore"], path: "Tests/MediCoreTests"),
    ]
)
