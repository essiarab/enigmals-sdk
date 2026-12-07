# Changelog

## 0.11.0 - 2026-12-07

- Added, the public SDK: the kits are open source under the Apache License 2.0 and published where
  anyone takes them with no token. `@essiarab/enigmals-web` and `@essiarab/enigmals-host` are on the
  public npm registry; the Android kit (`com.essiarab.enigmals:enigmals`, `enigmals-callscreen`,
  `enigmals-twa`, `enigmals-core`) is on Maven Central, signed, with its sources and javadoc; the
  iPhone kit is the Swift package of the public SDK repository (`essiarab/enigmals-sdk` on GitHub),
  its Rust core a binary target attached to that repository's release and checked by its checksum.
  That repository also holds the developer documents, the contract fixtures, the samples and the
  kits' licences: `LICENSE`, `NOTICE`, and `THIRD_PARTY_LICENSES` with the full licence texts and
  copyright notices of the code the kits bundle. The quick starts install from these places.
- Changed, the host kit holds only its host-side modules: the contracts, the protocol's schemas they
  are made of, the call token, the events' readers, the messaging host client and the host check (16
  files where it held 26). Its token functions take any tenant with an id and its secrets. Its public
  package ships the fixtures of protocol 2, of the host interfaces 2.0 and of `old-shell`.
- Added, the public site and its developer documents: the product page, pricing, security and the
  imprint, with the guide, the quick starts, the reference, the security overview and this changelog,
  as static pages with no script, built from an allow-list of the repository's documents.
- Added, the security overview (`docs/security-overview.md`): the keys, what is sealed and how, what
  the service sees, and the limits.
- Fixed, the deploy script: `swap` recreates each copy and the operations role even on the same tag,
  so that a restart to read the tenants' registry again happens; with the tenants' registry in the
  database (`CALLS_TENANTS_SOURCE=db`), `env`, `up` and `swap` need no `CALLS_TENANTS` and no push
  credential in the deploy folder's settings, but `CALLS_REGISTRY_KEY`, and never make a new key. A
  tenant source other than `env` or `db` is refused.
