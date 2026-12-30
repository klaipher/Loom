// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Loom",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "LoomBenchSupport", targets: ["LoomBenchSupport"]),
        .library(name: "LoomCore", targets: ["LoomCore"]),
        .library(name: "LoomCompiler", targets: ["LoomCompiler"]),
        .library(name: "LoomUI", targets: ["LoomUI"]),
        .library(name: "LoomNavigation", targets: ["LoomNavigation"]),
        .library(name: "LoomTools", targets: ["LoomTools"]),
        .library(name: "LoomGalleryDemos", targets: ["LoomGalleryDemos"]),
        .library(name: "LoomCommandLine", targets: ["LoomCommandLine"]),
        .library(name: "Loom2D", targets: ["Loom2D"]),
        .library(name: "LoomModelPayload", targets: ["LoomModelPayload"]),
        .library(name: "LoomWireBytes", targets: ["LoomWireBytes"]),
        .library(name: "LoomAssetWire", targets: ["LoomAssetWire"]),
        .library(name: "LoomPayloadTransport", targets: ["LoomPayloadTransport"]),
        .library(name: "LoomAssetClient", targets: ["LoomAssetClient"]),
        .library(name: "LoomAssetServer", targets: ["LoomAssetServer"]),
        .library(name: "LoomCMSVerifierServer", targets: ["LoomCMSVerifierServer"]),
        .library(name: "Loom3D", targets: ["Loom3D"]),
        .library(name: "LoomGLTF", targets: ["LoomGLTF"]),
        .library(name: "Loom3DPhysics", targets: ["Loom3DPhysics"]),
        .library(name: "LoomGame", targets: ["LoomGame"]),
        .library(name: "LoomAudioPayload", targets: ["LoomAudioPayload"]),
        .library(name: "LoomAudio", targets: ["LoomAudio"]),
        .executable(name: "loomc", targets: ["loomc"]),
    ],
    targets: [
        .target(name: "LoomBenchSupport"),
        .target(name: "LoomSupport"),
        .target(name: "LoomAtomic"),
        .target(name: "LoomGame", dependencies: ["LoomSupport"]),
        .target(name: "LoomTiledImport", dependencies: ["LoomGame", "LoomWireBytes", "LoomSupport"], linkerSettings: [.linkedLibrary("z")]),
        .target(name: "LoomCore", dependencies: ["LoomAtomic", "LoomGame", "LoomWireBytes", "LoomSupport"]),
        .target(name: "LoomCompiler", dependencies: ["LoomCore", "LoomGame", "LoomTiledImport", "LoomSupport"], resources: [.copy("Docs")]),
        .target(name: "LoomUI", dependencies: ["LoomCore", "LoomAtomic", "LoomSupport"]),
        .target(name: "LoomNavigation"),
        .target(name: "Loom2DAtomics"),
        .target(name: "LoomDeformables", dependencies: ["LoomSupport"]),
        .target(name: "Loom2D", dependencies: ["LoomCore", "LoomUI", "Loom2DAtomics", "LoomDeformables", "LoomGame", "LoomSupport"]),
        .target(name: "LoomWireBytes"),
        .target(name: "LoomAssetWire", dependencies: ["LoomWireBytes", "LoomSupport"]),
        .target(name: "LoomPayloadTransport", dependencies: ["LoomWireBytes"]),
        .target(name: "LoomAssetClient", dependencies: ["LoomAssetWire", "LoomCore"]),
        .target(name: "LoomServiceSandbox", linkerSettings: [.linkedFramework("Security")]),
        .target(name: "LoomAssetServer", dependencies: ["LoomAssetWire", "LoomWireBytes", "LoomServiceSandbox"], linkerSettings: [.linkedLibrary("z")]),
        .target(name: "LoomCMSVerifierServer", dependencies: ["LoomAssetWire", "LoomServiceSandbox"], linkerSettings: [.linkedFramework("Security")]),
        .target(name: "LoomModelPayload", dependencies: ["LoomWireBytes"]),
        .target(name: "Loom3D", dependencies: ["LoomCore", "LoomUI", "Loom3DPhysics", "LoomModelPayload", "LoomDeformables", "LoomGame", "LoomSupport"]),
        .target(name: "LoomGLTF", dependencies: ["LoomModelPayload", "LoomWireBytes", "LoomSupport"]),
        .target(name: "LoomAudioPayload", dependencies: ["LoomWireBytes"]),
        .target(name: "LoomAudio", dependencies: ["LoomCore", "LoomUI", "LoomAudioPayload", "LoomSupport"], linkerSettings: [.linkedFramework("AVFoundation")]),
        .target(name: "Loom3DPhysics", dependencies: ["Loom2DAtomics", "LoomSupport"]),
        .target(name: "LoomTools", dependencies: ["LoomCore", "LoomCompiler", "LoomUI", "LoomBenchSupport", "LoomAssetClient", "LoomAssetWire", "LoomSupport"]),
        .target(name: "LoomGalleryDemos", dependencies: ["LoomCore", "LoomCompiler", "LoomUI", "LoomTools", "LoomSupport"],
                resources: [.copy("Resources/message-finder.loom"), .copy("Resources/message-finder-mask.png")]),
        .target(name: "LoomFuzz", dependencies: ["LoomCore", "LoomCompiler", "LoomUI", "LoomModelPayload", "LoomAudioPayload", "Loom3D", "LoomGLTF", "LoomSupport"]),
        .target(name: "LoomCommandLine", dependencies: ["LoomCompiler", "LoomCore", "LoomUI", "LoomTools", "LoomFuzz", "LoomSupport"]),
        .executableTarget(name: "loomc", dependencies: ["LoomCommandLine"]),
        .executableTarget(name: "loombench", dependencies: ["LoomCompiler", "LoomCore", "LoomUI", "LoomBenchSupport", "LoomSupport"]),
        .executableTarget(name: "loom2dbench", dependencies: ["Loom2D", "LoomCompiler", "LoomCore", "LoomUI", "LoomSupport"]),
        .executableTarget(name: "loom3dphysbench", dependencies: ["Loom3DPhysics", "LoomSupport"]),
        .testTarget(name: "Loom2DTests", dependencies: ["LoomDeformables", "LoomGame", "Loom2D", "LoomCore", "LoomCompiler", "LoomUI", "LoomTools", "LoomGalleryDemos", "LoomSupport"]),
        .testTarget(name: "Loom3DTests", dependencies: ["LoomTools", "LoomGalleryDemos", "LoomGLTF", "LoomGame", "LoomDeformables", "Loom3D", "Loom3DPhysics", "Loom2D", "LoomCore", "LoomCompiler", "LoomUI", "LoomModelPayload"]),
        .testTarget(name: "LoomGLTFTests", dependencies: ["LoomGLTF", "LoomModelPayload", "Loom3D"]),
        .executableTarget(name: "loomaudiobench", dependencies: ["LoomAudio", "LoomAudioPayload", "LoomUI", "LoomSupport"]),
        .testTarget(name: "LoomAudioTests", dependencies: ["LoomAudio", "LoomAudioPayload", "LoomCore", "LoomCompiler", "LoomUI", "LoomSupport"]),
        .testTarget(name: "Loom3DPhysicsTests", dependencies: ["Loom3DPhysics"]),
        .testTarget(name: "LoomAssetTests", dependencies: ["LoomAssetServer", "LoomAssetClient", "LoomAssetWire", "LoomPayloadTransport", "LoomCMSVerifierServer", "LoomSupport"]),
        .testTarget(name: "LoomGameTests", dependencies: ["LoomGame", "LoomBenchSupport", "LoomTiledImport"]),
        .testTarget(name: "LoomTests", dependencies: ["LoomCore", "LoomCompiler", "LoomTools", "LoomSupport"]),
        .testTarget(name: "LoomUITests", dependencies: ["LoomCore", "LoomCompiler", "LoomUI", "LoomTools", "LoomFuzz", "LoomSupport"]),
    ],
    swiftLanguageModes: [.v6]
)

// Strict memory safety as an error and the Swift 7 upcoming features for every Swift target. No dynamic actor checks: a
// main-actor closure that C or a host still in the Swift 5 mode calls on another queue would trap at run time.
for target in package.targets where !["LoomAtomic", "Loom2DAtomics"].contains(target.name) {
    var settings: [SwiftSetting] = [
        .strictMemorySafety(), .treatWarning("StrictMemorySafety", as: .error),
        .unsafeFlags(["-Xfrontend", "-disable-dynamic-actor-isolation"]),
    ]
    settings += [
        "ExistentialAny", "InternalImportsByDefault", "MemberImportVisibility", "NonisolatedNonsendingByDefault",
        "InferIsolatedConformances", "ImmutableWeakCaptures",
    ].map { .enableUpcomingFeature($0) }
    // A new use of one of these is an error. A deprecated call that stays says why at its declaration (@diagnose).
    settings += [
        "DeprecatedDeclaration", "ExistentialAny", "ImplicitStrongCapture", "NoUsage", "SendableClosureCaptures",
        "UnnecessaryEffectMarker", "VariableNeverMutated",
    ].map { .treatWarning($0, as: .error) }
    target.swiftSettings = settings
}

for target in package.targets where ["LoomAtomic", "Loom2DAtomics"].contains(target.name) {
    target.cSettings = (target.cSettings ?? []) + [.unsafeFlags(["-Werror=deprecated-declarations"])]
}
