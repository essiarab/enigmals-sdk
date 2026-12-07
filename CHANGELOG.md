# Changelog

## 0.13.0 - 2026-12-07

- Added, pair rooms (the calls' host interface 2.2; messaging's stays 2.1), so that a host's app no
  longer runs its own peer-to-peer room for two people: two people who see and hear each other in a
  room opened for a context of the host's own (a practice session, an appointment), with nothing
  ringing and no call lock. The host's `room` callback is asked at each entry with `kind: 'pair'`
  and the context (no `host`; its answer has no `policy`) and names the person as the other side
  sees them; neither side learns the other's account id, though each browser learns the other's
  network addresses, as in any peer-to-peer call. The media go between the two browsers, directly
  where the network allows and through a TURN relay that cannot open them where it does not (public
  STUN; Metered's or the operator's TURN where configured; never Cloudflare's relay). The service
  relays the signals (`pair-signal`; an entry and a leave are told as `pair-peer` and `pair-left`)
  and keeps no record of the room, only each person's budget counters. `pairs/revoke` takes the two
  out of a pair room they share. The web kit: `client.rooms.pair(context)`, `createPairRoom` and the
  React entry's `usePairRoom`.
- Added, a tenant setting `rooms.pair`, off by default: pair rooms reach a host, and 2.2's pair
  question is asked of it, only once the operator switched them on for its tenant (`registry rooms
  <tenant> pair on|off [apply]`, `enigmals-deploy.sh` and `service/comms/bin/registry.js`; an env
  file's `CALLS_TENANT_<ID>_PAIR_ROOMS=1`); the console shows it read only. Off, `pair-enter` is
  refused `not_enabled` and the host is not asked, so a host of 2.0 or 2.1, which may allow `join` by
  person alone, never lets two people into a pair room.
- Added, the host API's `calls/of { users }` (the calls' host interface 2.2): the call each person is
  in now (`kind`: `pair` for a two-person call, with the other person and whether it was answered;
  `meeting`; `room` for an HD room), read from their call lock in one read of the store, writing
  nothing. A pair room or a link meeting holds no lock and is not listed. A host keeps no copy of
  who is in which call from the events.
- Changed, the public host kit ships `fixtures/tenant-names/names.json` without the first host's
  names: the templates, a made-up host's names and the ids refused, so that a host checks its own
  names against the kits' rule from the package.
- Changed, an HD or link room's `room` answer without a `policy` is refused (only a pair room's has none).
