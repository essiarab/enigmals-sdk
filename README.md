# EnigmaLS SDK

EnigmaLS is a service for calls, meetings and messaging that an app adds to its own pages and phone
apps. Messages are end-to-end encrypted, and a two-person call's media is encrypted between the two
devices; the security page says what the service sees, and the limits. This repository holds its kits, their documentation and examples, at
version 0.29.1. It is made from the service's own repository at each release: changes land
there, and an issue here reaches the same people.

Documentation: https://enigmals.essiarab.com/docs (also in [`docs/`](docs/guide.md) here).

| Kit | Where | Take it |
| :--- | :--- | :--- |
| Host kit, for your app's server: the call token, the host interfaces' contracts and fixtures, the events' readers, the host check | npm | `npm install @essiarab/enigmals-host@0.29.1` |
| Web kit, for your app's pages: the client, the encryption engine and its WebAssembly core, React hooks, the call engine, rooms | npm | `npm install @essiarab/enigmals-web@0.29.1` |
| Android kit: the call engine, Telecom, the ring's notifications, the default call screens, a Trusted Web Activity's entries | Maven Central | `implementation("com.essiarab.enigmals:enigmals:0.29.0")` (and `enigmals-callscreen`, `enigmals-twa`; Central has a minor release's kit, x.y.0, so a patch release names its minor's) |
| iPhone kit: the call engine, PushKit and CallKit, the default call screen, the notification and broadcast extensions' bodies | Swift Package Manager, this repository | `.package(url: "https://github.com/essiarab/enigmals-sdk.git", exact: "0.29.1")` |

## What is here

- `docs/`: the developer's guide (`docs/guide.md`), the quick starts and the reference of every
  contract and protocol.
- `phones/ios/Sources/`: the iPhone kit's sources, which `Package.swift` builds. Its Rust core
  (`E2eeCore`) is offered only at a release that carries its binary: an xcframework attached to this
  repository's release of the version, checked by its checksum.
- `phones/android/*/src/main/`: the Android kit's sources, for reading; an app takes the kit from
  Maven Central, where each artifact has its sources jar.
- `contracts/fixtures/`: the contract fixtures of protocol 2 and the host interfaces (2.0 and each
  minor version since), the same files the host kit ships for your tests.
- `samples/`: a made-up app's pages (plain JavaScript and React) and its host server. They run
  against an EnigmaLS service where the app has a tenant: `npm install` in `samples/`, then
  `SAMPLE_SECRET=<the tenant's secret> ENIGMALS_URL=<the service> node host/server.js`.

## Licence

Apache License 2.0 (`LICENSE`); third-party parts and their licences: `NOTICE` and
`THIRD_PARTY_LICENSES`. The EnigmaLS service is not part of this repository.
