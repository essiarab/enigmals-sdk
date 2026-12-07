# Changelog

## 0.12.0 - 2026-12-07

- Added, the operator's `registry notices <tenant> <code,code,...> [apply]` (`enigmals-deploy.sh` and
  `service/comms/bin/registry.js`): the only way to set a registry tenant's notices' codes, which the
  console shows read only.
- Changed, one implementation of the encryption's formats everywhere (step T3): the service opens a
  report's messages and files and checks device lists and hellos with the Rust core's WebAssembly,
  the same module of the formats every browser's engine runs (not the core's MLS part), loaded once
  per process at its first use (a few milliseconds and a few MB; a reported file's segments on
  Node's own AES, so the file never enters the module). The formats' bytes are unchanged, pinned by
  the shared vectors. The web kit no longer carries the JavaScript copies of the formats
  (`shared/seal`, which its `exports` never named): 7 files fewer in the package (`shared/seal`'s six
  modules and one declaration, 37.6 KB), about 31 KB less in all, as its engine's encodings
  (`keys/engine/platform/bytes.js`) are now its own module, with the same `bytes` object. The host
  kit is unchanged.

- Added, presence and a host's notices (decoupling D6, `docs/design/presence.md`): a host app needs no
  socket server of its own for its live events or its people's statuses.
  - The service's `presence` area: a person's status (`online`, `away`, `busy`, `in_call`,
    `offline`) worked out from their pages (connected, and idle when every page says so), their call
    lock and their host's standing (`busy` until an instant, or with no `until` until the host sets
    another mode), told only to the pages that asked about them. Nothing written per heartbeat or
    connection: the last status told is written only when it changes (one compare-and-set in the
    state store; an in-call recheck that finds the same status writes nothing), deleted when the
    person goes offline, and kept at most 24 hours after it was last written
    (`calls_presence_changes_total`). A person's presence events have a budget of their own (60 a
    minute, 1,000 an hour).
  - Call protocol 2 gains `presence:of` (acknowledged), `presence:idle`, `presence:status`,
    `presence:own`; `visibility` is now kept (a page that never says it counts as not shown). A new
    scenario, `presence`, pins the five events; the service and the web client replay it.
  - Host interfaces 2.1, additive: the optional callback `presence` (the viewer's standing and whom
    they may see; a host without it has presence off), `presence/set`, `presence/refresh`,
    `presence/shown`, `presence/online`; `notices` to up to 500 people at once (`users`) answering
    `shown`, the people with a page on screen; a tenant's notices of a minute
    (`CALLS_NOTICES_PER_MINUTE`, 1,200; `429 too-many` past it); usage's `notices`, each person a
    call names (`calls_host_notices_total`); a tenant's `_NOTICES` is held to its registry record's
    rule (at most 40 codes, none a protocol event's name: the service refuses to start otherwise);
    messaging's `notify` request says `shown`; a ring's `onScreen`, when the host leaves it out, is
    the service's own. `INTERFACE` is `2.1`; 2.0's fixtures stay, 2.1's cases are new files
    (`presence-*`, `api-notices-many`, `api-notices-too-many`, `api-presence-*` with
    `api-presence-set-busy`, `notify-shown`, `api-status-interfaces-2-1`); the host check asks a
    door of 2.1 its `presence` cases (`--interface 2.0` leaves them out).
  - The web kit: `createPresence(socket)` and `client.presence` (`of`, `status`, `state`,
    `subscribe`, `idle`), and the React hooks `usePresence(ids)` and `useHostNotice(code, handler)`;
    the client says its page's `visibility` on every page, whatever the host's presence (its
    `idle` only when the page calls `presence.idle`).
  - The documents: the reference, the guide, the quick starts and the security pages say 2.1 and
    what presence lets the service see and keep (the reference's version sentences and the site's
    menu now come from the contracts).

- Fixed, the public site: every response says `Cache-Control: no-transform`, so the edge adds no
  bot-detection script to its pages (Cloudflare's JavaScript detections, which a free zone cannot
  switch off; the Content-Security-Policy refused it, now it is not sent at all).

- Fixed, the public site and the developer documents, held against the code and the deployment:
  - a report: the reporter's device gives the keys of the messages it chose to the service, which
    opens exactly those and keeps them as a record for the host (the pages said the keys went to the
    host's app, and that the service never sees a message's words);
  - captions: a browser's own speech recognition may send the microphone's audio to the browser
    vendor's servers, and an encrypted room's line goes to the service in clear while the room's
    transcript is on; a small meeting's chat without a group is relayed by the service readable;
  - the public entrance (Cloudflare) ends TLS and so sees what the service sees as it passes; the
    call token's `sid` reaches the service and the page, so it must be no credential;
  - the host kit's fixtures are `@essiarab/enigmals-host/fixtures/<folder>/<file>.json` (the
    documents said `fixtures/v2/…`, which does not resolve);
  - the iPhone package of 0.11.0 offers no `E2eeCore` (its release carries no binary); `EnigmaLSCore`
    is used by the shell and the call screen, not by the extensions' products;
  - a message's refusal is `rate_limited`, not `too-many` (a call link's code); `useConversation`
    takes `{ key }`; the web kit holds one sentence, the `assistant` notice in six languages;
  - an HD meeting's 50 people include at most 12 senders; relayed traffic is counted per month, the
    other usage per day; a notification the host does not word in time is the service's default;
  - the samples run against a service with a tenant (the local stack is the service repository's),
    and a tenant kept in the registry is set in the tenants' console; the kits are open source, the
    service's code is not, and the public SDK repository holds the phone kits' sources (the npm
    packages hold the other two kits' code).
