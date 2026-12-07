# Changelog

## 0.16.0 - 2026-12-07

- Added, `client.request` sends a binary body (an `ArrayBuffer`, a typed array or `DataView`, a
  `Blob`) as it is, `application/octet-stream` unless the request's headers name its type; a JSON
  body goes as JSON as before. A host's piece of speech for the service's captions
  (`POST /api/calls/speech/:peerId`) goes through it.
- Added, `useRoomMedia(live, { e2e })`: an encrypted room's media keys (`live.encrypt`'s `keys`)
  for the room's media from React; the media open with them, and open again when they change. The
  hook could not encrypt a room's media before.
- Changed, `client.rooms`' requests are asked once more after `auth.refresh` when the service
  answers 401, with the renewed token, as `client.request`'s are.
- Changed, a live room's `error` is `not_found` for a room that is not there for the person (the
  service's 404, which names no code); it was `''`, as for a request that did not reach the service.
- Added, to the host kit, what every host's server wrote alike beside it
  (`docs/quickstart/host-server.md`):
  - `calls/reader`: `createReader` of the calls' events (`cs:ev:<tenant>`), the consumer group, the
    claims, the tries and the stop of `messaging/reader`, each entry read by `fromEntry`; an entry
    that holds a ring's ticket or the phones it rang (`ring.started`, `call.missed`) is removed from
    the stream once taken.
  - `calls/client` and `keys/client`: `createApiClient` of the calls' host API (a person in the path
    for `users/export` and `users/delete`, a `GET`'s fields in the query, one try more after a
    connection error, never after a time-out; a refusal's `status`, and `refusal` the contract's
    word) and of the key directory's keys-2, beside `messaging/client`.
  - `door`: `createDoor({ area, tenants, tenant, answers, logger, now })`, the callbacks' door free of any
    web framework: the host token checked with `verifyHostToken`, a callback the host does not
    answer a 404, the request and the answer held to the contract, an answer of none a 404, a
    failure logged, each area's bodies, and `unreadable(tooLarge)` for a body the parser refused.
  - `outbox`: `createOutbox({ store, handlers, logger, ... })`, host API calls carried out at least
    once from the host's own store through a port (`add`, `claim`, `remove`, `retry`): a lease, a
    back-off up to an hour, a call the service does not know yet waiting up to two hours, a refusal
    dropped and told to `onDrop`.
- Changed, `messaging/reader`'s `createReader` takes `stream`, `read`, `label` and `forget` (the
  calls' reader is made of it); messaging's defaults are as before.
- Changed, `messaging/client` rejects a service it could not reach, that did not answer in time or
  answered no JSON with the code `unavailable`, and a call the contract does not have with `invalid`
  (both errors were uncoded before).
- Added the person's call as a store on the phone bridge (`createShell`, `docs/design/web-client.md`):
  `lockState` (`{ call, heard }`, kept current from `call-state` and told to its subscribers),
  `noteLock(answer)` for a call the host heard otherwise, `askLock(socket)`, which asks the service
  and resolves its answer for the host's call engines, and `useLock(shell)` in React. A page's call
  buttons read the kit's lock instead of a copy of their own; a meeting the phone's app holds, as an
  ask answers it, opens for the pages listening as a `call-state` would.
- Fixed the phone bridge's companions: the latest call's name is kept after its companions went
  (`companions.of`, `useCompanion`: `shown` false, the name still there), as a page's call bar
  needs it on the pages after the call's; another call's name replaces it.
