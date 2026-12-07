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
// - EnigmaLSCallScreen: the default call screen, which an app may replace with its own.
// - E2eeCore: the Rust core's bindings over its xcframework, a binary target attached to this
//   repository's release of the version, checked by its checksum (offered once a release has one).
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
        .library(name: "EnigmaLSShell", targets: ["EnigmaLSShell"]),
        .library(name: "EnigmaLSCallScreen", targets: ["EnigmaLSCallScreen"])
    ],
    dependencies: [
        // WebRTC of the calls: LiveKit's build (module WebRTC, RTC classes), pinned exact
        .package(url: "https://github.com/webrtc-sdk/Specs.git", exact: "150.7871.09")
    ],
    targets: [
        .target(name: "EnigmaLSCore", path: "\(kit)/Sources/EnigmaLSCore"),
        .target(name: "EnigmaLSBroadcast", path: "\(kit)/Sources/EnigmaLSBroadcast"),
        .target(name: "EnigmaLSNotify", path: "\(kit)/Sources/EnigmaLSNotify"),
        .target(name: "EnigmaLSShell",
                dependencies: ["EnigmaLSCore", "EnigmaLSBroadcast", .product(name: "WebRTC", package: "Specs")],
                path: "\(kit)/Sources/EnigmaLSShell",
                resources: [.process("Resources")]),
        .target(name: "EnigmaLSCallScreen", dependencies: ["EnigmaLSCore", "EnigmaLSShell"], path: "\(kit)/Sources/EnigmaLSCallScreen")
    ]
)

let coreAssetURL = ""
let coreAssetChecksum = ""

if !coreAssetURL.isEmpty {
    package.products.append(.library(name: "E2eeCore", targets: ["E2eeCore"]))
    package.targets += [
        .binaryTarget(name: "E2eeCoreFFI", url: coreAssetURL, checksum: coreAssetChecksum),
        .target(name: "E2eeCore", dependencies: ["E2eeCoreFFI"], path: "\(kit)/Sources/E2eeCore")
    ]
}
