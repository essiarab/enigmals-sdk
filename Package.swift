// swift-tools-version: 5.9
import PackageDescription

// The EnigmaLS iPhone kit (docs/quickstart/iphone.md), as the public SDK repository holds it: an
// app takes it by this repository's address at a release's tag, exactly.
//
// - EnigmaLSCore: the call engine's logic in pure Swift on Foundation, with no UIKit, CallKit or
//   WebRTC type in it.
// - EnigmaLSShell: PushKit, CallKit, WebRTC, the device key, the service's routes, the blur, the
//   screen share's receiver, the words in six languages, and what the app configures
//   (EnigmaLSConfiguration).
// - EnigmaLSBroadcast: the broadcast upload extension's body; it depends on nothing.
// - EnigmaLSNotify: the notification service extension's body; it depends on nothing.
// - EnigmaLSPlace: a person's place given while the app is closed: the facade for the app's bridge and
//   the location push extension's body; it depends on EnigmaLSKeys alone.
// - EnigmaLSCallScreen: the default call screen, which an app may replace with its own.
// - EnigmaLSKeys: the end-to-end encryption's keys of the phone (Secure Enclave, Keychain) under the
//   names the app gives (EnigmaLSKeysConfiguration).
// - EnigmaLSCapacitor: for a page in Capacitor's web view, the keys plugin and the calls' plugin the
//   app's own plugins subclass.
// - EnigmaLSAI (optional): AI on the phone without a server (captions, transcripts, summaries,
//   questions, drafts, translation), with kit-shipped open models it downloads and checks; it runs
//   no model itself. EnigmaLSAIWhisper (whisper.cpp, MIT) and EnigmaLSAILlama (llama.cpp, MIT) are its
//   runtimes, binary targets of their projects' releases (llama.cpp's has no simulator); an app takes
//   those it wants. EnigmaLSAICapacitor: the page's AI plugin.
// - E2eeCore: the Rust core's bindings over its xcframework, a binary target attached to this
//   repository's release of the version, checked by its checksum (offered once a release has one).
//   EnigmaLSAIVault, with it: the kept transcripts and summaries synced to the person's other devices
//   through their vault, over the core.
//
// Made from the private repository's root Package.swift by scripts/release/mirror.mjs, which fills
// in the core's address and checksum; the products and targets are the same, without the tests.
let kit = "phones/ios"

let package = Package(
    name: "EnigmaLS",
    defaultLocalization: "en",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "EnigmaLSCore", targets: ["EnigmaLSCore"]),
        .library(name: "EnigmaLSBroadcast", targets: ["EnigmaLSBroadcast"]),
        .library(name: "EnigmaLSNotify", targets: ["EnigmaLSNotify"]),
        .library(name: "EnigmaLSPlace", targets: ["EnigmaLSPlace"]),
        .library(name: "EnigmaLSShell", targets: ["EnigmaLSShell"]),
        .library(name: "EnigmaLSCallScreen", targets: ["EnigmaLSCallScreen"]),
        .library(name: "EnigmaLSKeys", targets: ["EnigmaLSKeys"]),
        .library(name: "EnigmaLSCapacitor", targets: ["EnigmaLSCapacitor"]),
        .library(name: "EnigmaLSAI", targets: ["EnigmaLSAI"]),
        .library(name: "EnigmaLSAIWhisper", targets: ["EnigmaLSAIWhisper"]),
        .library(name: "EnigmaLSAILlama", targets: ["EnigmaLSAILlama"]),
        .library(name: "EnigmaLSAICapacitor", targets: ["EnigmaLSAICapacitor"])
    ],
    dependencies: [
        // WebRTC of the calls: LiveKit's build (module WebRTC, RTC classes), pinned exact
        .package(url: "https://github.com/webrtc-sdk/Specs.git", exact: "150.7871.09"),
        // Capacitor, for EnigmaLSCapacitor alone: its 8th major version, the app's own pin within it
        .package(url: "https://github.com/ionic-team/capacitor-swift-pm.git", "8.0.0"..<"9.0.0")
    ],
    targets: [
        .target(name: "EnigmaLSCore", path: "\(kit)/Sources/EnigmaLSCore"),
        .target(name: "EnigmaLSBroadcast", path: "\(kit)/Sources/EnigmaLSBroadcast"),
        .target(name: "EnigmaLSNotify", path: "\(kit)/Sources/EnigmaLSNotify"),
        .target(name: "EnigmaLSPlace", dependencies: ["EnigmaLSKeys"], path: "\(kit)/Sources/EnigmaLSPlace"),
        .target(name: "EnigmaLSShell",
                dependencies: ["EnigmaLSCore", "EnigmaLSBroadcast", .product(name: "WebRTC", package: "Specs")],
                path: "\(kit)/Sources/EnigmaLSShell",
                resources: [.process("Resources")]),
        .target(name: "EnigmaLSCallScreen", dependencies: ["EnigmaLSCore", "EnigmaLSShell"], path: "\(kit)/Sources/EnigmaLSCallScreen"),
        .target(name: "EnigmaLSKeys", path: "\(kit)/Sources/EnigmaLSKeys"),
        .target(name: "EnigmaLSCapacitor",
                dependencies: ["EnigmaLSKeys", "EnigmaLSShell", "EnigmaLSNotify",
                               .product(name: "Capacitor", package: "capacitor-swift-pm"),
                               // Capacitor's headers import Cordova's module (as Capacitor's own plugin template takes both)
                               .product(name: "Cordova", package: "capacitor-swift-pm")],
                path: "\(kit)/Sources/EnigmaLSCapacitor"),
        .target(name: "EnigmaLSAI", dependencies: ["EnigmaLSCore"], path: "\(kit)/Sources/EnigmaLSAI",
                resources: [.process("Resources")]),
        .binaryTarget(name: "whisper",
                      url: "https://github.com/ggml-org/whisper.cpp/releases/download/b5907/whisper-b5907-xcframework.zip",
                      checksum: "2482ad38f3c8f25a0521d284c9ad3e5838aaa812f57c936f32624b9b7b1bc36c"),
        .target(name: "EnigmaLSAIWhisper", dependencies: ["EnigmaLSAI", "whisper"], path: "\(kit)/Sources/EnigmaLSAIWhisper"),
        .binaryTarget(name: "llama",
                      url: "https://github.com/ggml-org/llama.cpp/releases/download/b13171/llama-b13171-xcframework.zip",
                      checksum: "63ce4af225bd12da9bfde5afe81bcb4e98c9e18a7d8ca6781e8dbc978870a271"),
        .target(name: "EnigmaLSAILlama", dependencies: ["EnigmaLSAI", "llama"], path: "\(kit)/Sources/EnigmaLSAILlama"),
        .target(name: "EnigmaLSAICapacitor",
                dependencies: ["EnigmaLSAI", "EnigmaLSCore", "EnigmaLSCapacitor", "EnigmaLSShell",
                               .product(name: "Capacitor", package: "capacitor-swift-pm"),
                               .product(name: "Cordova", package: "capacitor-swift-pm")],
                path: "\(kit)/Sources/EnigmaLSAICapacitor")
    ]
)

let coreAssetURL = ""
let coreAssetChecksum = ""

if !coreAssetURL.isEmpty {
    package.products.append(.library(name: "E2eeCore", targets: ["E2eeCore"]))
    package.products.append(.library(name: "EnigmaLSAIVault", targets: ["EnigmaLSAIVault"]))
    package.targets += [
        .binaryTarget(name: "E2eeCoreFFI", url: coreAssetURL, checksum: coreAssetChecksum),
        .target(name: "E2eeCore", dependencies: ["E2eeCoreFFI"], path: "\(kit)/Sources/E2eeCore"),
        .target(name: "EnigmaLSAIVault", dependencies: ["E2eeCore", "EnigmaLSAI", "EnigmaLSCore", "EnigmaLSKeys"],
                path: "\(kit)/Sources/EnigmaLSAIVault")
    ]
}
