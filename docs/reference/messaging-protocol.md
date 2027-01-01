# The messaging protocol

What a person's device and the service say to each other over the socket for messages, and to the
key directory for keys. **The web kit speaks it for you**; read this only to write a client of your
own or to follow what the kit does.

- **Transport**: Socket.IO on the service's address, the same connection as the calls', with the
  person's call token and the version it speaks (`auth: { token, v: 2 }`,
  [call-host.md](call-host.md#tokens)).
- **Encryption**: every message is sealed on the sender's device with MLS (RFC 9420) and opened
  only on the readers' devices. The service stores and relays sealed bodies (`body`, `sealed`), the
  MLS handshake (`commit`, `welcome`, key packages) and metadata; it never holds a key that opens
  them. A device proves which device it is (`id:hello`) before it may send.
- **Acknowledgements**: every event a device sends is acknowledged `{ ok: true, ... }` or
  `{ ok: false, code }` (`refused`, `rate_limited`, `invalid`, `not_found`, `unbound`, ...). A
  refusal says nothing more about another person.
- **Version**: 2, the calls' number too (one socket). Loose, as every contract
  ([versions.md](versions.md)). Version 2 has version 1's events; its ids are opaque (a person's 1 to
  64 of `A-Z a-z 0-9 _ -`, never `guest_…`; the service's own of the same alphabet) and a
  conversation's `context` is the host's own. The sealed contents stay `v: 1`: nothing a device sealed
  changes, and a reply's `from` inside the seal is an id of the same grammar.
- **Scenarios**: every behaviour is a fixture (`contracts/fixtures/v2/messaging-protocol/`, in the host
  kit `@essiarab/enigmals-host/fixtures/messaging-protocol/`), replayed by the service's and the web
  kit's tests. The encryption's vectors are `contracts/fixtures/e2ee/`, in the service's repository.

## Every event and scenario

Made from the socket's schemas and the fixtures; see [how](README.md#how-these-documents-are-made).
The fields are the top level of each payload (`?`: optional).

<!-- generated: messaging-protocol -->
### What a device sends

| Event | Request | Acknowledgement |
| :--- | :--- | :--- |
| `msg:sync` | `since?` integer (0 or more) | `ok` `true`, `now` integer (0 or more), `conversations` list of object (at most 200 items), `more` boolean, `total?` integer (0 or more) |
| `conv:open` | `key` string (1 to 200 characters), `context?` object or null | `ok` `true`, `conversation` object |
| `msg:send` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `clientId` string (1 to 200 characters), `kind` `"application"`, `"proposal"`, `"commit"`, `epoch` integer (0 or more), `body` string (1 to 524288 characters, matching `^[A-Za-z0-9_-]+$`), `sealed?` string (1 to 96000 characters, matching `^[A-Za-z0-9_-]+$`), `quiet?` boolean, `until?` integer (0 or more), `shared?` `true`, `files?` list of id (1 to 64 of `A-Z a-z 0-9 _ -`) (1 to 10 items), `commit?` object, `external?` boolean, `info?` string (1 to 524288 characters, matching `^[A-Za-z0-9_-]+$`), `welcome?` object, `to?` list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (1 to 20 items), `for?` list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (1 to 20 items) | `ok` `true`, `message` object, `dup?` boolean |
| `msg:redact` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `id` id (1 to 64 of `A-Z a-z 0-9 _ -`), `of?` id (1 to 64 of `A-Z a-z 0-9 _ -`) | `ok` `true`, `message` object, `dup?` boolean |
| `conv:timer` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `seconds` `0` or `86400` or `604800` or `2592000` | `ok` `true`, `conversation` object |
| `msg:read` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `seq` integer (0 or more) | `ok` `true`, `read` integer (0 or more), `unread` integer (0 or more) |
| `msg:got` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `seq` integer (0 or more) | `ok` `true`, `got` integer (0 or more) |
| `msg:device` | `device` string (matching `^[A-Za-z0-9_-]{8,64}$`), `kit` string (matching `^[0-9A-Za-z.+-]{1,40}$`), `counts` object, `stood?` object | `ok` `true` |
| `msg:typing` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `on` boolean | none |
| `msg:history` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `before?` integer (1 or more), `after?` integer (0 or more), `sinceRev?` integer (0 or more), `limit?` integer (1 to 100) | `ok` `true`, `messages` list of object (at most 100 items), `more` boolean, `rev` integer (0 or more) |
| `msg:upload` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `size` integer (1 or more) | `ok` `true`, `upload` object |
| `msg:files` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `ids` list of id (1 to 64 of `A-Z a-z 0-9 _ -`) (1 to 50 items) | `ok` `true`, `files` list of object (at most 50 items) |
| `msg:report` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `items` list of object (1 to 50 items) | `ok` `true`, `ref` id (1 to 64 of `A-Z a-z 0-9 _ -`) |
| `msg:push` | `web?` object, `phone?` object, `lang?` string (matching `^[a-z]{2,3}(-[A-Za-z0-9]{2,8})*$`) | `ok` `true` |
| `msg:push:off` | `endpoint?` string (1 to 1024 characters), `token?` string (32 to 4096 characters, matching `^[A-Za-z0-9_:-]+$`) | `ok` `true`, `removed` boolean |
| `msg:extras` | none | `ok` `true`, `gifs` boolean, `gifsReady` boolean, `previews` boolean |
| `msg:gifs` | `q?` string (at most 200 characters), `lang?` string (matching `^[a-z]{2,3}(-[A-Za-z0-9]{2,8})*$`) | `ok` `true`, `gifs` list of object (at most 50 items) |
| `msg:preview` | `url` string (1 to 2000 characters) | `ok` `true`, `preview` object or null |
| `mls:publish` | `device` string (matching `^[A-Za-z0-9_-]{8,64}$`), `packages` list of string (1 to 16384 characters, matching `^[A-Za-z0-9_-]+$`) (1 to 100 items), `cred?` `1` or `2` | `ok` `true`, `stored` integer (0 or more), `total` integer (0 or more) |
| `mls:claim` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `users` list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (1 to 20 items), `cred?` `2` | `ok` `true`, `packages` list of object, `cred?` `1` or `2` |
| `mls:welcomes` | `device` string (matching `^[A-Za-z0-9_-]{8,64}$`), `done?` list of object (at most 100 items) | `ok` `true`, `welcomes` list of object (at most 100 items) |
| `mls:info` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`) | `ok` `true`, `epoch` integer (0 or more), `info?` string (1 to 524288 characters, matching `^[A-Za-z0-9_-]+$`), `wait?` `true` |
| `mls:info:give` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `epoch` integer (0 or more), `info` string (1 to 524288 characters, matching `^[A-Za-z0-9_-]+$`) | `ok` `true`, `kept` boolean |
| `conv:watch` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `on` boolean | `ok` `true` |
| `msg:reads` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `seq` integer (1 or more), `after?` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `limit?` integer (1 to 100) | `ok` `true`, `count` integer (0 or more), `of` integer (0 or more), `reads` list of object (at most 100 items), `next?` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) |
| `conv:notify` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `mode` `"all"`, `"mentions"`, `"off"`, `until?` integer (0 or more) or null | `ok` `true`, `notify` object |
| `grp:list` | none | `ok` `true`, `groups` list of object (at most 50 items) |
| `grp:get` | `id` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `after?` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `limit?` integer (1 to 100) | `ok` `true`, `group` object |
| `grp:create` | `name` string (at most 60 characters), `people` list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (1 to 19 items) | `ok` `true`, `group` object |
| `grp:invite` | `id` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `people` list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (1 to 19 items) | `ok` `true`, `group` object |
| `grp:answer` | `id` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `yes` boolean | `ok` `true`, `group?` object |
| `grp:leave` | `id` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | `ok` `true` |
| `grp:remove` | `id` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `user` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | `ok` `true`, `group` object |
| `grp:role` | `id` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `user` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `role` `"admin"`, `"member"` | `ok` `true`, `group` object |
| `grp:set` | `id` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `name?` string (at most 60 characters), `invite?` `"admins"`, `"members"`, `send?` `"admins"`, `"members"` | `ok` `true`, `group` object |
| `grp:quiet` | `id` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `user` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `on` boolean | `ok` `true`, `group` object |
| `loc:share` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `share` id (1 to 64 of `A-Z a-z 0-9 _ -`), `how` `"standing"`, `"live"`, `"once"`, `forS?` integer (60 to 28800), `epoch` integer (0 or more), `sealed` string (700 characters, matching `^[A-Za-z0-9_-]+$`) | `ok` `true`, `now` integer (0 or more), `until?` integer (0 or more) |
| `loc:put` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `share` id (1 to 64 of `A-Z a-z 0-9 _ -`), `epoch` integer (0 or more), `sealed` string (700 characters, matching `^[A-Za-z0-9_-]+$`) | `ok` `true`, `now` integer (0 or more), `until?` integer (0 or more) |
| `loc:stop` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`) | `ok` `true` |
| `loc:get` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `ask?` boolean | `ok` `true`, `now` integer (0 or more), `places` list of object (at most 256 items), `away?` list of object (at most 256 items) |
| `loc:mine` | none | `ok` `true`, `now` integer (0 or more), `shares` list of object (at most 100 items), `away?` list of object (at most 3 items) |
| `loc:away:set` | `key` string (122 characters, matching `^[A-Za-z0-9_-]+$`), `agree` string (122 characters, matching `^[A-Za-z0-9_-]+$`), `cert` object, `push` object, `platform` `"ios"`, `"android"`, `app` string (1 to 40 characters) | `ok` `true`, `now` integer (0 or more), `n` integer (0 or more), `everyS` integer (0 or more) |
| `loc:away:off` | none | `ok` `true` |
| `loc:base` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `epoch` integer (0 or more), `to` object, `wrap` object | `ok` `true` |

### What the service sends

| Event | Fields |
| :--- | :--- |
| `msg:new` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `message` object, `clientId?` string (1 to 200 characters) |
| `msg:changed` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `message` object |
| `msg:read` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `user` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `seq` integer (0 or more) |
| `msg:typing` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `user` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `on` boolean |
| `conv:changed` | `conversation` object |
| `conv:gone` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`) |
| `mls:welcome` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `epoch` integer (0 or more), `body` string (1 to 524288 characters, matching `^[A-Za-z0-9_-]+$`) |
| `mls:needed` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `epoch` integer (0 or more), `add` list of object (at most 100 items), `remove` list of object (at most 100 items), `must` boolean, `by?` object |
| `mls:info:wanted` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `epoch` integer (0 or more) |
| `mls:low` | `device` string (matching `^[A-Za-z0-9_-]{8,64}$`), `left` integer (0 or more) |
| `grp:changed` | `id` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `action` `"created"`, `"invited"`, `"joined"`, `"declined"`, `"left"`, `"removed"`, `"deleted"`, `"ended"`, `"role"`, `"set"`, `"quiet"`, `user?` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `rev?` integer (0 or more) |
| `loc:at` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `now` integer (0 or more), `place` object |
| `loc:gone` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `user` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `share` id (1 to 64 of `A-Z a-z 0-9 _ -`) |
| `loc:wanted` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`) |
| `loc:base-wanted` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `epoch` integer (0 or more), `to` list of object (1 to 256 items) |

### The key directory

What a device sends:

| Event | Request | Acknowledgement |
| :--- | :--- | :--- |
| `id:hello` | `device` string (matching `^[A-Za-z0-9_-]{22}$`), `challenge` string (matching `^[A-Za-z0-9_-]{22}$`), `sig` string (80 to 120 characters, matching `^[A-Za-z0-9_-]+$`); or `device` string (matching `^[A-Za-z0-9_-]{22}$`), `ts` integer (0 or more), `nonce` string (matching `^[A-Za-z0-9_-]{22}$`), `sig` string (80 to 120 characters, matching `^[A-Za-z0-9_-]+$`), `challenge?` any | `ok` `true`, `gen` integer (1 or more), `rev` integer (1 or more), `back?` integer (0 or more), `vault?` object, `log?` `true` |
| `id:setup` | `ak` string (matching `^[A-Za-z0-9_-]{122}$`), `list` object | `ok` `true`, `gen` integer (1 or more), `rev` `1` |
| `id:list` | `list` object, `hello?` object | `ok` `true`, `rev` integer (1 or more) |
| `id:mls` | `device` string (matching `^[A-Za-z0-9_-]{22}$`), `key` string (43 to 2800 characters, matching `^[A-Za-z0-9_-]+$`), `sig` string (80 to 120 characters, matching `^[A-Za-z0-9_-]+$`) | `ok` `true` |
| `id:guests` | `device` string (matching `^[A-Za-z0-9_-]{22}$`), `until` integer (0 or more), `sig` string (80 to 120 characters, matching `^[A-Za-z0-9_-]+$`) | `ok` `true` |
| `id:get` | `users` list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (1 to 50 items) | `ok` `true`, `users` list of object (at most 50 items) |
| `id:past` | `user` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `device` string (matching `^[A-Za-z0-9_-]{22}$`) | `ok` `true`, `ak` string (matching `^[A-Za-z0-9_-]{122}$`), `gen` integer (1 or more), `cert` object, `mls` list of object (at most 4 items), `at` integer (0 or more) |
| `id:log` | `name?` string (matching `^[A-Za-z0-9_-]{43}$`), `epoch?` integer (0 or more) | `ok` `true`, `name` string (matching `^[A-Za-z0-9_-]{43}$`), `start` integer (0 or more), `vrf` string (matching `^[A-Za-z0-9_-]{43}$`), `key` string (matching `^[A-Za-z0-9_-]{122}$`), `point?` object, `points` list of object (at most 1000 items), `more` boolean |
| `id:log:proof` | `users` list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (1 to 20 items) | `ok` `true`, `name` string (matching `^[A-Za-z0-9_-]{43}$`), `epoch?` integer (0 or more), `root?` string (matching `^[A-Za-z0-9_-]{43}$`), `users` list of object (at most 20 items) |
| `id:log:own` | `since` integer (1 or more) | `ok` `true`, `name` string (matching `^[A-Za-z0-9_-]{43}$`), `count` integer (0 or more), `epoch?` integer (0 or more), `root?` string (matching `^[A-Za-z0-9_-]{43}$`), `proof?` string (1 to 1400000 characters, matching `^[A-Za-z0-9_-]+$`), `entries` list of object or null (at most 200 items) |
| `id:log:grew` | `name` string (matching `^[A-Za-z0-9_-]{43}$`), `epoch` integer (0 or more) | `ok` `true`, `proof` string (1 to 1400000 characters, matching `^[A-Za-z0-9_-]+$`) |
| `id:log:points` | `name` string (matching `^[A-Za-z0-9_-]{43}$`), `from` integer (0 or more), `to` integer (0 or more) | `ok` `true`, `points` list of object (at most 1000 items) |
| `vault:get` | `name` string (at most 200 characters, matching `^[A-Za-z0-9_-]+(?:\/[A-Za-z0-9_-]+){0,3}$`) | `ok` `true`, `name` string (at most 200 characters, matching `^[A-Za-z0-9_-]+(?:\/[A-Za-z0-9_-]+){0,3}$`), `rev` integer (1 or more), `blob` string (1 to 524288 characters, matching `^[A-Za-z0-9_-]+$`) |
| `vault:put` | `name` string (at most 200 characters, matching `^[A-Za-z0-9_-]+(?:\/[A-Za-z0-9_-]+){0,3}$`), `rev` integer (0 or more), `to?` integer (1 to 4503599627370496), `blob` string (1 to 524288 characters, matching `^[A-Za-z0-9_-]+$`) | `ok` `true`, `rev` integer (1 or more) |
| `vault:list` | `prefix?` string (at most 200 characters, matching `^[A-Za-z0-9_/-]*$`), `after?` string (at most 200 characters, matching `^[A-Za-z0-9_-]+(?:\/[A-Za-z0-9_-]+){0,3}$`) | `ok` `true`, `items` list of object (at most 500 items), `used` integer (0 or more), `quota` integer (0 or more), `more` boolean |
| `vault:delete` | `name` string (at most 200 characters, matching `^[A-Za-z0-9_-]+(?:\/[A-Za-z0-9_-]+){0,3}$`), `rev` integer (1 or more) | `ok` `true` |
| `dev:open` | `point` string (matching `^[A-Za-z0-9_-]{22}$`) | `ok` `true`, `expiresAt` integer (0 or more) |
| `dev:relay` | `point` string (matching `^[A-Za-z0-9_-]{22}$`), `data` string (1 to 65536 characters, matching `^[A-Za-z0-9_-]+$`) | `ok` `true` |

What the directory sends:

| Event | Fields |
| :--- | :--- |
| `id:changed` | `user` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `gen` integer (1 or more), `rev` integer (1 or more) |
| `vault:changed` | `name` string (at most 200 characters, matching `^[A-Za-z0-9_-]+(?:\/[A-Za-z0-9_-]+){0,3}$`), `rev` integer (1 or more) |
| `dev:relay` | `point` string (matching `^[A-Za-z0-9_-]{22}$`), `data` string (1 to 65536 characters, matching `^[A-Za-z0-9_-]+$`) |

### Scenarios (85)

- `v2/messaging-protocol/block-stops-next-send.json`: Ben blocks Ana: the next send of either is refused, and neither side is told why
- `v2/messaging-protocol/burst-keeps-order.json`: Five sends in a burst, unacknowledged: handled one at a time, in the order they came
- `v2/messaging-protocol/claim-credential-version.json`: A claim of version 2 is given version 2 packages only where every device asked for (and every one in the group) has one; with Cara's laptop of an older page, version 1 for all; a claim that does not ask is answered as before
- `v2/messaging-protocol/closed-then-reopened.json`: After a block is lifted, opening the conversation asks the host again, and it can be written to
- `v2/messaging-protocol/commit-names-a-device-without-a-leaf.json`: Cara's device has no leaf in the group any more, and the service, whose log lost the commit that removed it, waits for its removal: a member's device says so in a commit that changes nobody (devices.drop alone); one of nobody in the group is refused, and messages go again
- `v2/messaging-protocol/commit-names-devices.json`: A commit names the people and the devices it changes; one that adds a device of someone the roster does not hold is refused, one that names no devices is not a commit
- `v2/messaging-protocol/commit-race-stale-epoch.json`: Two devices commit at the same epoch: the first is taken, the second is refused with the epoch it missed, and its sender commits again on top
- `v2/messaging-protocol/conversation-removed.json`: The host has a conversation removed whole (0.25.0): Ana's open laptop is told that it is gone; Ben's phone, away meanwhile, learns it from the count of its next sync and reads the list again
- `v2/messaging-protocol/external-commit-own-device.json`: Ben's new laptop joins the conversation by itself: it reads the group information and commits its own add
- `v2/messaging-protocol/external-commit-stranger-refused.json`: Dan, no member, can neither read the group information nor join by an external commit
- `v2/messaging-protocol/file-ticket-and-ref.json`: Ben sends a file he encrypted: a ticket, the bytes over HTTP to the service's own door, a ref, the message naming the file, a fresh address for Ana
- `v2/messaging-protocol/file-too-large.json`: A file over the limit gets no ticket; one over its ticket's size is refused at the door
- `v2/messaging-protocol/foreign-file-refused.json`: Ana names a file Ben uploaded: refused, nothing delivered
- `v2/messaging-protocol/got-moves-forward.json`: A device tells how far it fetched and stored: forward only, kept per device, shown to nobody
- `v2/messaging-protocol/group-admins.json`: Ana names Ben an admin: he takes Dan's invitation back and cannot remove Ana; Cara, a member, names nobody; unnamed, Ben removes nobody
- `v2/messaging-protocol/group-announcement.json`: Ana makes her group an announcement group: Cara reads and no longer sends, Ana still does; Cara cannot change it back
- `v2/messaging-protocol/group-companions.json`: Dan's group, where his parents and Cara's mother come with them: she is in as Cara comes in and out as Cara leaves; Dan's father goes when the host says so, and never by himself
- `v2/messaging-protocol/group-joined-reads-from-joining.json`: Dan accepts: the host states him in, the members are asked to add him, the first commit welcomes him; he reads from his joining on
- `v2/messaging-protocol/group-leave-keeps-until.json`: Cara leaves: she keeps what she could read up to then, gets nothing after, cannot send; the members are asked to remove her
- `v2/messaging-protocol/group-list-trimmed.json`: A group of 25: Dan, asked, sees it in his list with 20 of its people, his own row first, and how many; Ana reads it whole, its owner and admin first; above 20 only its leaders ask
- `v2/messaging-protocol/group-member-quiet.json`: Ben, an admin of the group the host handed over, makes Cara read-only; he cannot make Ana read-only, Cara cannot make Dan; Ana lets Cara send again
- `v2/messaging-protocol/group-over-ceiling.json`: A tenant whose ceiling is 3: a group of 4 handed over is ignored, Ana's group of 4 refused before the host is asked, her group of 3 made
- `v2/messaging-protocol/group-pending-cap.json`: A group of a tenant whose groups have at most 2 invitations unanswered: Ana's third is refused before the host is asked; once she takes one back, the host is asked and its rule refuses Dan
- `v2/messaging-protocol/group-send-and-read.json`: Ana writes to the group: Ben and Cara get it, Dan (invited) does not; Cara's read is shown to the others
- `v2/messaging-protocol/group-start-and-welcome.json`: Ana starts the group's MLS group: Ben and Cara are welcomed; Dan, only invited, is not, and cannot claim nor be claimed
- `v2/messaging-protocol/handover-roster.json`: Ana hands Ben's conversation to Cara: Cara is in, Ana left; Ben's device is asked to change the MLS group; Cara is welcomed and writes, Ana no longer can
- `v2/messaging-protocol/history-after-oldest-first.json`: A page after a seq comes oldest first: the three after seq 2 are 3, 4 and 5, then the one after 5 is 6, and nothing is left
- `v2/messaging-protocol/history-before-newest-first.json`: A page before a seq comes newest first: the three before seq 5 are 4, 3 and 2, then the one before 2 is the commit that added Ben
- `v2/messaging-protocol/history-pages.json`: 120 messages, read back newest first, 50 a page
- `v2/messaging-protocol/host-system-line-once.json`: The host writes a missed call into the conversation: one line, however many times it is told
- `v2/messaging-protocol/info-when-asked.json`: Above 50 members in, the group information rides only the commits that add or remove someone: Dan's laptop, joining by itself, finds it older than the group's epoch and is told to wait; the group's connected devices are asked, Ben's phone gives it, and Dan's laptop reads it when it asks again
- `v2/messaging-protocol/key-packages-publish-claim-low.json`: Ben's phone publishes key packages; each claim takes one; when one is left the phone is told, and the last is reused
- `v2/messaging-protocol/key-share-for-one.json`: Ana shares keys with Ben alone: the entry reaches every reader, its sealed content Ben and her own devices only
- `v2/messaging-protocol/large-group-host-told.json`: In a class of 60 the host is told each message with its readers counted, not named, and a read without the class being told
- `v2/messaging-protocol/large-group-send.json`: A class of 60: Ana starts its group, her message reaches all 59 others, and every pupil writes to the class
- `v2/messaging-protocol/lease-ran-out-asks-again.json`: A day without asking: the next send asks the host once more before it is taken
- `v2/messaging-protocol/location-away-ask.json`: Ana looks where Ben is while his app is closed: his phone is woken, once a minute at most, and gives his place by itself
- `v2/messaging-protocol/location-away-beat.json`: With nobody asking, Ben's closed phone is woken an hour after his last place, not before
- `v2/messaging-protocol/location-away-budget.json`: Asked again and again, Ben's closed phone is woken twenty times, and once more every six minutes
- `v2/messaging-protocol/location-away-cert-over.json`: Ben has not opened the app for a month: his phone gives nothing more, and Ana and the host are told so
- `v2/messaging-protocol/location-away-denied.json`: Ben took the permission away: his phone says so, the host is told, and Ana sees why there is no new place
- `v2/messaging-protocol/location-away-ends.json`: Ben's phone is forgotten as he switches it off, and as the host no longer says he may: its door is shut at once
- `v2/messaging-protocol/location-away-lapsed-share.json`: Ben's share with no end ran out after a week without a place: his closed phone begins it again; one he stops is not begun for him in his name
- `v2/messaging-protocol/location-away-refused.json`: A post nobody certified, one seen before, one signed by another key: one answer for all, and nothing of who is there
- `v2/messaging-protocol/location-away-stale-epoch.json`: The group changed while Ben's app was closed: his phone is refused a place for the epoch before, and is given the new base a member's device wrapped for it
- `v2/messaging-protocol/location-live-ends.json`: Ben shares live for 15 minutes: it is over by the service's clock, whatever his device goes on sending
- `v2/messaging-protocol/location-once.json`: A place sent once is seen for its time and takes no newer one; a new share takes its place
- `v2/messaging-protocol/location-right-lost.json`: The host takes the right back: Ana's share ends and she can start none; Cara, who never had it, sees and shares nothing of her own
- `v2/messaging-protocol/location-standing.json`: Ana shares where she is with no end: Ben has each new place, asks for one, and it is over once she stops
- `v2/messaging-protocol/mention-hint-notifies.json`: In a class of 22, Ana writes twice within five minutes: the second names Cara (a mention, said by Ana's device), so she alone is asked about again
- `v2/messaging-protocol/messages-disappear.json`: Ana may set the group's timer, Ben may not: after a day, the messages sent from then on go
- `v2/messaging-protocol/moderator-redacts.json`: Ana moderates the group: she erases Ben's message, which Cara, who does not moderate, cannot
- `v2/messaging-protocol/named-committer.json`: Ben signs in on a new laptop: the group's devices are asked to add it, and the service names who commits: Ben's phone, a device of the person whose new device it is
- `v2/messaging-protocol/new-device-needs-commit.json`: Ben signs in on a new laptop: the conversation's members are asked to add the device, and the laptop is welcomed
- `v2/messaging-protocol/non-member-refused.json`: Dan opens and writes to Ana and Ben's conversation: refused each time, nothing more said, the host counts it
- `v2/messaging-protocol/notify-batches-of-20.json`: In a class of 22, 21 readers with a phone: the host is asked in two batches, 20 and 1 (never 21 in one, outside its contract)
- `v2/messaging-protocol/notify-coalesced.json`: In a class of 22, Ana writes four times: Ben and Cara are asked about once, Cara again after she read, both again five minutes on
- `v2/messaging-protocol/notify-setting.json`: Ben sets the class's notifications: mentions and replies only, then muted for 8 hours, then all again; while off he is not asked about, then he is
- `v2/messaging-protocol/offline-catch-up.json`: Ben's phone was away while Ana wrote twice: on its return a sync names the conversation, a history since its rev brings both
- `v2/messaging-protocol/old-device-left-out-above-50.json`: Above 50 members in, a group holds version 2 leaves alone: Cara's laptop, of an older page, has no version 2 package and is left out of the claim; a claim that does not ask for version 2 is refused
- `v2/messaging-protocol/open-unknown-key-asks-host-once.json`: The first open of a key asks the host; every later open, by anyone in it, is served from the conversation
- `v2/messaging-protocol/order-and-direct-apart.json`: Ana and Dan reach each other directly: Dan's order page shows the order's conversation only; their direct lines are a page of their own
- `v2/messaging-protocol/over-ceiling-refused.json`: A tenant whose ceiling is 50: its host's year group of 256 and a class of 60 are refused, a class of 50 is taken
- `v2/messaging-protocol/pair-revoked-closes.json`: The host closes the pair's conversation: both are told it cannot be written to, sends are refused
- `v2/messaging-protocol/quiet-entry-no-unread.json`: A reaction is a quiet entry: delivered, but not unread, not the list's last line, and no alert
- `v2/messaging-protocol/rate-limited.json`: Thirty sends a minute are taken; the 31st is refused as rate limited and never delivered
- `v2/messaging-protocol/read-reaches-own-devices.json`: In a class of 60 Ben's read reaches his own devices alone: nobody else's, unless they watch
- `v2/messaging-protocol/read-reaches-watchers-only.json`: In a class of 22, Cara reads: Ben, watching, sees her mark, Ana does not; the host is told at once, then not again within 30 s, then her latest
- `v2/messaging-protocol/read-receipt-and-device-sync.json`: Ben reads on his laptop: Ana sees the receipt, Ben's phone clears its unread at once, the host is told
- `v2/messaging-protocol/reads-on-request.json`: In a class of 22, Ana opens her message's details: seen by 1 of the 21 others, Ben, by id; Dan, no member, is refused
- `v2/messaging-protocol/redact-erases-sealed.json`: Ben redacts a message with a file: the service erases its key frame, its sealed content and its file; only a tombstone stays
- `v2/messaging-protocol/redact-own-message.json`: Ana redacts her message: its ciphertext goes, a tombstone keeps its place, Ben is told; Ben cannot redact hers
- `v2/messaging-protocol/redact-what-a-deletion-left.json`: An edit that a deletion of before 0.30.0 left behind: Ben's device names the deleted message (`of`), and the service erases a quiet entry of his after it, once; a message, Ana's entry, or one of a message that is there still is refused
- `v2/messaging-protocol/roster-change-one-row.json`: Eve joins a class of 60: the others are told her row alone, she is told the conversation whole
- `v2/messaging-protocol/same-clientId-twice.json`: A send retried with the same clientId is the same message: saved once, no sequence number spent
- `v2/messaging-protocol/sealed-and-key-frame.json`: An application entry is two parts: the key frame (an MLS message) and the sealed content, which is the history; one without the other is not taken
- `v2/messaging-protocol/send-ack-deliver.json`: Ana writes to Ben: acknowledged with its sequence, delivered to Ben and told to the host as metadata
- `v2/messaging-protocol/send-waits-for-removal-commit.json`: Cara is removed: until a member's device commits her removal, nothing can be sent; then it can, and nothing is sealed to her
- `v2/messaging-protocol/two-conversations-merged.json`: Two conversations merged by time on one page: Ben's order with Ana and their direct one; Ana's page also shows her other order with Ben; a send goes to the order's
- `v2/messaging-protocol/two-devices-echo.json`: Ana writes from her laptop: her phone gets it too, with its clientId; Ben gets it without
- `v2/messaging-protocol/typing-lapses.json`: Ana types: Ben sees it, and it lapses after 5 s without another; Ana is not told of her own
- `v2/messaging-protocol/unbound-socket-refused.json`: A socket the key directory has not bound to a device may read, but not send, publish, upload or report delivery; a bound device publishes for itself only
- `v2/messaging-protocol/watch-and-typing.json`: In a class of 22, Ana types: Ben, who has it on screen, sees it and its lapse; Cara, who does not, sees nothing; nobody who is no member may watch
- `v2/messaging-protocol/welcome-kept-once.json`: Ana's first commit adds Ben's phone and Cara's laptop, both away: one welcome, kept once for the commit, is fetched by each when it comes back, and given once
- `v2/messaging-protocol/welcome-waits-for-offline-device.json`: Ben's laptop is away when it is added: its welcome waits, and is fetched when it comes back
<!-- end generated -->
