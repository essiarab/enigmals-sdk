# Changelog

## 0.15.0 - 2026-12-07

- Added, what a host's web pages needed beside the client and kept copies of
  (`docs/design/web-client.md`): the socket of the moment, `client.connection.socket()`, with a
  `socket` event at each change and `useSocket()` in React, so that a call's hooks, the reach sensor
  and a host's own listeners speak on the kit's connection; a `refused` event when the kit's socket
  is turned down for good; `connection.load`, socket.io-client's `io` loaded when the connection
  opens; `client.request(method, path, options)`, the service's HTTP door with the person's token.
- Changed, the client's requests of the service's HTTP door (call links, a phone's start code,
  `client.request`) are asked once more after `auth.refresh` when the service answers 401.
- Changed, `client.push.register(device)` resolves with the service's answer: `{ ok: true }`, or
  `{ ok: false, code }` (the service's code, `replaced`, `forgotten` or `closed`). It returned
  nothing before.
- Fixed, an `ok` answer of the service without what the client reads (`msg:sync` without
  `conversations`, say) threw `conversations is not iterable` in the store: the acknowledgements
  and events the client reads are checked, and one that does not hold what it needs is a
  `diagnostic` (code `answer`) and `malformed`, never a throw.
- Added, messaging's host interface 2.2: `users/export` lists the person's devices of the message
  notifications (`devices`, the latest registered first: `kind` `browser` or `app`, an app's
  `platform`, a browser's push service as `service`, a `fingerprint` of 16 hex digits from the
  SHA-256 of the endpoint or token, `lang`, `registeredAt`, `seenAt`), never their push credentials
  (a browser's endpoint and keys, a phone's token) nor the session that registered them; and
  `users/delete` counts those it forgot (`deleted.devices`). Both optional: a host of 2.0 or 2.1
  reads past them. New cases `api-users-export-devices`, `api-users-delete-devices` and
  `api-status-interfaces-2-2`.
- Changed, messaging's `users/delete` is refused `unavailable` when the devices of the notifications
  cannot be forgotten (they were left behind silently before), so the host asks again; and the
  calls' `DELETE users/<id>` forgets the person's devices of the message notifications too, as
  messaging's own deletion does.
- Fixed, the reference's "Since" column names the earliest version of a call's cases (messaging's
  `status` read 2.1, from its 2.1 case).
