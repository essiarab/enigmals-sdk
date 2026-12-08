# Changelog

## 0.20.0 - 2026-12-08

- Added, the phone registry (docs/design/host-completeness.md K4a, S1 and W6; the calls' host
  interface 2.5, additive; call protocol 2 gains `phone:pair`, `phone:people-token` and
  `phone:checks`). For a tenant whose record says `phones: 'service'` (`CALLS_TENANT_<ID>_PHONES`;
  `registry phones <id> service|host`), the service keeps its people's phones, one row a phone in
  `phones` (a person's 5 most recently seen; gone 180 days unseen): the signed-in page asks
  `phone:pair { endpoint? }` for a one-time code (32 bytes, 5 minutes, once, in the strict store) and
  hands it to its app, which pairs at `POST /api/calls/native/pair` (201 `{ registered, dev }`, 401
  `PAIR_INVALID`; an older store build's body too); a code of a session that ended since, or made
  before every session of the account ended, pairs nothing; a token another account had moves (its
  old row and app socket go), a VoIP token moves. `POST /api/calls/native/status` (a page's call
  token) answers `{ registered, native, calls?, dev?, missing?, update? }`, `native` from the row and
  the tenant's rollout (`calls.native`: off, testers, ios, android, on); `POST native/checks` keeps
  the app's checklist and tells the pages `phone:checks`; `DELETE native/phone` forgets the phone.
  `authorize`'s `to[].devices` and `from.device` may be left out: the callee's kept phones ring (a
  call link's maker's too), and `device` is never asked. The avatars' lookup moves with the rows:
  `phone:people-token` (only its hash kept) and `GET /api/calls/native/people/<ref>`, which asks the
  host's `people` with `avatar: true` (2.5: the answer's `avatar`, a JPEG, PNG or WebP of at most
  48 KB) and answers `{ v: 1, name, avatar }`, 404 for every refusal, 120 an hour a token, nothing
  kept. The host API's `PUT phones` (1 to 100 rows: a hand-over with a dry run, the host's ids kept so
  tags and Recents handles hold; an older build's pairing a host forwards; the same rows again change
  nothing) and `GET phones` (`phones/list`: no token or key); `sessions/end`, `users/shut` and
  `devices/forget` forget the rows; `users/export`'s `phones` and `users/delete`'s `deleted.phones`.
  Messaging's notifications read a person's paired phones from the registry (one row a phone; a
  page's `msg:push` of a paired phone notes its language there), and `phones-merge <tenant> [apply]`
  (the deploy script's, `service/comms/bin/phones-merge.js`) takes messaging's own rows of paired
  phones out after the switch. Tokens are kept as messaging's notifications keep a phone's token,
  never answered, exported or logged; stated on the security pages. The web kit:
  `client.native.pair`, `status`, `peopleToken`, `forget`; the shell's iPhone checklist says
  `registered` from the last status answer. The kits pair, report the checklist and look people up at
  the service's routes by default (Android `HttpHostApi(base)`; the iPhone plugin's `pairPath` and
  `peopleLookup`); a host that keeps its phones names its own as before. The host kit's
  `startFakeService` keeps the phones handed to it (`phones: 'service'`, `.phones`). A tenant whose
  host keeps its phones is served as before.

- Added, quiet hours for notifications, the push half (docs/design/host-completeness.md K4b, S10;
  the calls' host interface **2.5** and messaging's **2.5**, additive; call protocol 2 gains
  `quiet:get` and `quiet:set`). For a tenant whose record turns them on (`quiet: { on: true }`;
  `CALLS_TENANT_<ID>_QUIET_HOURS=1`; `registry quiet <id> on|off`, also through the deploy script),
  the service keeps each person's window (from `start` to `end`, minutes of the day, over midnight
  when the end comes first, on an IANA zone's clock, its changes included) in `quietHours`: a page
  reads and sets it (`quiet:get`, `quiet:set`, refused `not_enabled` while the tenant has them off),
  a host hands its people's windows over with `PUT quiet` (1 to 100, a dry run first) and asks
  `quiet/of` who is inside now and until when (its mail stays its own to hold). A `push/send` person
  that says `hold` (never an `urgent` one; `about`, the account it is about) and a message's
  notification (unless the host's `notify` answer says `hold: false`) to a person inside their window
  is **held sealed until their quiet hours end, then deleted**: its title, locator, tag and a
  phone's line, never its text, sealed under the tenant's quiet key (AES-256-GCM, derived from
  `CALLS_SEAL_KEY` or the tenant's own with its id) in `heldPushes`, at most 200 a person, gone a day
  after the window by a TTL index; nothing is held without the seal key. `push/send` answers `held`.
  One sweep a minute a copy, only while a tenant has them on, claims each person whose window ended
  (two copies send once), takes their rows and sends one summary to their devices (the tenant's name
  over up to five titles joined by " · " and "+N", the one locator they share, tag
  `quiet-summary`; no new words), then tells the host `quiet.released { user, held }`. A block
  (`pairs/revoke`) and a shut account (`users/shut`) take out what is about the person;
  `users/export` answers `quiet` and `held` (opened), `users/delete` `deleted.quiet` and
  `deleted.held`. Stated on the security pages; docs/design/push.md section 3 now says what is held.
  The web kit: `client.quiet` (`get`, `set`, kept in the client and shared), `useQuietHours()`,
  `localTimeZone()`. The host kit's stand-in keeps windows, holds a `hold` (`quiet: 'on'`) and makes a
  window's end (`releaseQuiet(user)`). A tenant without the setting is served as before.

- Security, a reported file's type (a daily security review, 8 December): `reports/evidence` and
  `reports/file` passed a reported file's declared type on unchecked, so a host's admin page could
  serve a page or an SVG declared a picture as one. The service now checks it as the kits check a
  chat's files (the type list and the first bytes, `service/messaging/src/media/types.js`, pinned to
  the web kit's by a test): the evidence says a type off the list as `application/octet-stream` and
  leaves out a thumbnail that is no picture, and `reports/file` answers `type` (optional, messaging's
  host interface 2.5), the declared type only when the opened bytes begin as its
  do, `application/octet-stream` otherwise. Serve a reported file as that `type`, never as the
  evidence's declared one. New cases: `api-reports-file-type.json`, `api-reports-file-unchecked.json`,
  `api-reports-evidence-types.json`.

- Added, a host's read of the groups the service keeps (docs/design/host-completeness.md K3b, as
  built; messaging's host interface 2.5, additive), so a host keeps no copy of its groups: the host
  API's `groups/get` (`GET groups/get?id`: the group whole, `{ id, key, name, creator, members:
  [{ user, state, by, invitedAt, joinedAt, leftAt }], createdAt, rosterRev }`, `not_found` for one
  the service does not keep) and `groups/of` (`POST { users: 1 to 100, states?, after?, limit? }`:
  the groups any of them has a row in, by their ids, a page of at most 100, `next` the next page's
  `after`), one indexed read each; `not_found` both where the service keeps no groups of the tenant.
  The host kit's stand-in answers both from the groups handed to it. New cases: `api-groups-get.json`,
  `api-groups-get-unknown.json`, `api-groups-of.json`, `api-groups-of-next.json`,
  `api-status-interfaces-2-5.json`.

- Added, a block closes rooms too (the calls' host interface 2.5, additive): `pairs/revoke` takes an
  optional `rooms: true`, with which each person's rows in the rooms the other hosts that are not
  over (HD and link rooms) are taken out, out of the room first where they are in it, wait for it or
  are signed up to it (`room.left`), so an invitation or a sign-up made before the block no longer
  opens the room or an open meeting link's details: the `room` callback is asked again at their next
  read or join. A row a moderator removed stays. The answer's `removed` counts the rows taken out
  (only when `rooms` is asked); without it `pairs/revoke` does what it did. The stand-in answers
  `removed: 0` (it holds no rooms). New case: `api-pairs-revoke-rooms.json`.
