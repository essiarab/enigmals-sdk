# Changelog

## 0.27.0 - 2026-12-23

The service, the web kits (the client, the engine) and both phone kits. Nothing changes for a tenant that does not turn
it on, and nothing new is asked of a phone. The service first, then the host's word, then the apps: older kits and hosts go
on as before, and a new kit against an older service says that it cannot (`getState().away.error`) and does the rest.

- Added: a person's place given while the app is closed (`docs/design/away-places.md`). A phone answers when somebody who may
  asks, and at a pace the host states, never of itself. The place is sealed on the phone for the conversation's people
  as before, by a key made in its hardware for places alone, which its page certifies for a month at each opening. After
  a month without one it gives none.
- The host decides who: a roster's `away: { everyS }` (0: only when asked; else 30 minutes to 4 hours), beside a `locate` with
  `standing`, and `rouse`, whose closed phones a member's ask wakes (messaging host interface 2.10). `locations` and
  `users/export` say what is known of a phone, and the event `locations.away` when it stops being able to answer, or
  can again. Never where anybody is, and **who asked is kept nowhere and told to nobody**.
- A phone is woken once a minute at most, whoever asks, and out of 20 asks that come back one every six minutes; the
  phone keeps the same limits itself.
- A new door on the service's public address, `POST /api/msg/v1/places` (4 KB, no session: the phone's key signs each post). The
  gateway of `deploy/` lets it through already; a host that passes the service's paths on itself adds this one.
- A group that moved on while a phone was closed: a member's page wraps the new key for that phone alone, asked by the
  service. A phone that is behind gives nothing sealed for who was removed.
- The web client: `LocationPort.away`, the app's bridge (`keys`, `hold`, `drop`); `useLocation().away`; `usePlaces(conv).away` says of each
  phone this person may wake whether it answers, and why not.
- Android: `EnigmalsConfig.place` (`PlaceConfig`, `PlaceFinder`), `EnigmalsPlace` (`keys`, `hold`, `drop`, `holds`, `last`), `PlaceConfig.given` after
  each place taken, a third parameter `late` of `Enigmals.onPushMessage`. No new permission and no new library: an app that turns
  it on adds the location permissions itself.
- iPhone: the new product `EnigmaLSPlace`: `EnigmaLSPlace` for the app's bridge and `EnigmaLSLocationPushService`, the location push
  service extension's body. An app that turns it on needs the capability Location Push Service Extension and "Always".
  `EnigmaLSKeys`: `SecureKeyStore.agree` and `deleteDeviceKey`.
- The service's APNs sender sends location pushes (`<bundle id>.location-query`) with the key the rings use, its FCM sender the
  data message. Nothing to set.
- The stand-in of the service for a host's tests: `away(user, { state, platform })`, and `away` in `locations`.
