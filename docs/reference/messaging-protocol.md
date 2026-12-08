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
| `msg:sync` | `since?` integer (0 or more) | `ok` `true`, `now` integer (0 or more), `conversations` list of object (at most 200 items), `more` boolean |
| `conv:open` | `key` string (1 to 200 characters), `context?` object or null | `ok` `true`, `conversation` object |
| `msg:send` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `clientId` string (1 to 200 characters), `kind` `"application"`, `"proposal"`, `"commit"`, `epoch` integer (0 or more), `body` string (1 to 524288 characters, matching `^[A-Za-z0-9_-]+$`), `sealed?` string (1 to 96000 characters, matching `^[A-Za-z0-9_-]+$`), `quiet?` boolean, `shared?` `true`, `files?` list of id (1 to 64 of `A-Z a-z 0-9 _ -`) (1 to 10 items), `commit?` object, `external?` boolean, `info?` string (1 to 524288 characters, matching `^[A-Za-z0-9_-]+$`), `welcome?` object | `ok` `true`, `message` object, `dup?` boolean |
| `msg:redact` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `id` id (1 to 64 of `A-Z a-z 0-9 _ -`) | `ok` `true`, `message` object |
| `msg:read` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `seq` integer (0 or more) | `ok` `true`, `read` integer (0 or more), `unread` integer (0 or more) |
| `msg:got` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `seq` integer (0 or more) | `ok` `true`, `got` integer (0 or more) |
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
| `mls:publish` | `device` string (matching `^[A-Za-z0-9_-]{8,64}$`), `packages` list of string (1 to 16384 characters, matching `^[A-Za-z0-9_-]+$`) (1 to 100 items) | `ok` `true`, `stored` integer (0 or more), `total` integer (0 or more) |
| `mls:claim` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `users` list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (1 to 20 items) | `ok` `true`, `packages` list of object |
| `mls:welcomes` | `device` string (matching `^[A-Za-z0-9_-]{8,64}$`) | `ok` `true`, `welcomes` list of object (at most 100 items) |
| `mls:info` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`) | `ok` `true`, `epoch` integer (0 or more), `info` string (1 to 524288 characters, matching `^[A-Za-z0-9_-]+$`) |
| `grp:list` | none | `ok` `true`, `groups` list of object (at most 50 items) |
| `grp:get` | `id` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | `ok` `true`, `group` object |
| `grp:create` | `name` string (at most 60 characters), `people` list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (1 to 19 items) | `ok` `true`, `group` object |
| `grp:invite` | `id` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `people` list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (1 to 19 items) | `ok` `true`, `group` object |
| `grp:answer` | `id` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `yes` boolean | `ok` `true`, `group?` object |
| `grp:leave` | `id` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | `ok` `true` |
| `grp:remove` | `id` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `user` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | `ok` `true`, `group` object |

### What the service sends

| Event | Fields |
| :--- | :--- |
| `msg:new` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `message` object, `clientId?` string (1 to 200 characters) |
| `msg:changed` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `message` object |
| `msg:read` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `user` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `seq` integer (0 or more) |
| `msg:typing` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `user` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `on` boolean |
| `conv:changed` | `conversation` object |
| `mls:welcome` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `epoch` integer (0 or more), `body` string (1 to 524288 characters, matching `^[A-Za-z0-9_-]+$`) |
| `mls:needed` | `conv` id (1 to 64 of `A-Z a-z 0-9 _ -`), `epoch` integer (0 or more), `add` list of object (at most 100 items), `remove` list of object (at most 100 items), `must` boolean |
| `mls:low` | `device` string (matching `^[A-Za-z0-9_-]{8,64}$`), `left` integer (0 or more) |
| `grp:changed` | `id` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `action` `"created"`, `"invited"`, `"joined"`, `"declined"`, `"left"`, `"removed"`, `"deleted"`, `"ended"` |

### The key directory

What a device sends:

| Event | Request | Acknowledgement |
| :--- | :--- | :--- |
| `id:hello` | `device` string (matching `^[A-Za-z0-9_-]{22}$`), `ts` integer (0 or more), `nonce` string (matching `^[A-Za-z0-9_-]{22}$`), `sig` string (80 to 120 characters, matching `^[A-Za-z0-9_-]+$`) | `ok` `true`, `gen` integer (1 or more), `rev` integer (1 or more) |
| `id:setup` | `ak` string (matching `^[A-Za-z0-9_-]{122}$`), `list` object | `ok` `true`, `gen` integer (1 or more), `rev` `1` |
| `id:list` | `list` object, `hello?` object | `ok` `true`, `rev` integer (1 or more) |
| `id:get` | `users` list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (1 to 50 items) | `ok` `true`, `users` list of object (at most 50 items) |
| `vault:get` | `name` string (at most 200 characters, matching `^[A-Za-z0-9_-]+(?:\/[A-Za-z0-9_-]+){0,3}$`) | `ok` `true`, `name` string (at most 200 characters, matching `^[A-Za-z0-9_-]+(?:\/[A-Za-z0-9_-]+){0,3}$`), `rev` integer (1 or more), `blob` string (1 to 524288 characters, matching `^[A-Za-z0-9_-]+$`) |
| `vault:put` | `name` string (at most 200 characters, matching `^[A-Za-z0-9_-]+(?:\/[A-Za-z0-9_-]+){0,3}$`), `rev` integer (0 or more), `blob` string (1 to 524288 characters, matching `^[A-Za-z0-9_-]+$`) | `ok` `true`, `rev` integer (1 or more) |
| `vault:list` | `prefix?` string (at most 200 characters, matching `^[A-Za-z0-9_/-]*$`), `after?` string (at most 200 characters, matching `^[A-Za-z0-9_-]+(?:\/[A-Za-z0-9_-]+){0,3}$`) | `ok` `true`, `items` list of object (at most 500 items), `used` integer (0 or more), `quota` integer (0 or more), `more` boolean |
| `vault:delete` | `name` string (at most 200 characters, matching `^[A-Za-z0-9_-]+(?:\/[A-Za-z0-9_-]+){0,3}$`), `rev` integer (1 or more) | `ok` `true` |
| `dev:open` | `point` string (matching `^[A-Za-z0-9_-]{22}$`) | `ok` `true`, `expiresAt` integer (0 or more) |
| `dev:relay` | `point` string (matching `^[A-Za-z0-9_-]{22}$`), `data` string (1 to 65536 characters, matching `^[A-Za-z0-9_-]+$`) | `ok` `true` |

What the directory sends:

| Event | Fields |
| :--- | :--- |
| `id:changed` | `user` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `gen` integer (1 or more), `rev` integer (1 or more) |
| `dev:relay` | `point` string (matching `^[A-Za-z0-9_-]{22}$`), `data` string (1 to 65536 characters, matching `^[A-Za-z0-9_-]+$`) |

### Scenarios (42)

- `v2/messaging-protocol/block-stops-next-send.json`: Ben blocks Ana: the next send of either is refused, and neither side is told why
- `v2/messaging-protocol/burst-keeps-order.json`: Five sends in a burst, unacknowledged: handled one at a time, in the order they came
- `v2/messaging-protocol/closed-then-reopened.json`: After a block is lifted, opening the conversation asks the host again, and it can be written to
- `v2/messaging-protocol/commit-names-devices.json`: A commit names the people and the devices it changes; one that adds a device of someone the roster does not hold is refused, one that names no devices is not a commit
- `v2/messaging-protocol/commit-race-stale-epoch.json`: Two devices commit at the same epoch: the first is taken, the second is refused with the epoch it missed, and its sender commits again on top
- `v2/messaging-protocol/external-commit-own-device.json`: Ben's new laptop joins the conversation by itself: it reads the group information and commits its own add
- `v2/messaging-protocol/external-commit-stranger-refused.json`: Dan, no member, can neither read the group information nor join by an external commit
- `v2/messaging-protocol/file-ticket-and-ref.json`: Ben sends a file he encrypted: a ticket, the bytes over HTTP to the service's own door, a ref, the message naming the file, a fresh address for Ana
- `v2/messaging-protocol/file-too-large.json`: A file over the limit gets no ticket; one over its ticket's size is refused at the door
- `v2/messaging-protocol/foreign-file-refused.json`: Ana names a file Ben uploaded: refused, nothing delivered
- `v2/messaging-protocol/got-moves-forward.json`: A device tells how far it fetched and stored: forward only, kept per device, shown to nobody
- `v2/messaging-protocol/group-joined-reads-from-joining.json`: Dan accepts: the host states him in, the members are asked to add him, the first commit welcomes him; he reads from his joining on
- `v2/messaging-protocol/group-leave-keeps-until.json`: Cara leaves: she keeps what she could read up to then, gets nothing after, cannot send; the members are asked to remove her
- `v2/messaging-protocol/group-send-and-read.json`: Ana writes to the group: Ben and Cara get it, Dan (invited) does not; Cara's read is shown to the others
- `v2/messaging-protocol/group-start-and-welcome.json`: Ana starts the group's MLS group: Ben and Cara are welcomed; Dan, only invited, is not, and cannot claim nor be claimed
- `v2/messaging-protocol/handover-roster.json`: Ana hands Ben's conversation to Cara: Cara is in, Ana left; Ben's device is asked to change the MLS group; Cara is welcomed and writes, Ana no longer can
- `v2/messaging-protocol/history-after-oldest-first.json`: A page after a seq comes oldest first: the three after seq 2 are 3, 4 and 5, then the one after 5 is 6, and nothing is left
- `v2/messaging-protocol/history-before-newest-first.json`: A page before a seq comes newest first: the three before seq 5 are 4, 3 and 2, then the one before 2 is the commit that added Ben
- `v2/messaging-protocol/history-pages.json`: 120 messages, read back newest first, 50 a page
- `v2/messaging-protocol/host-system-line-once.json`: The host writes a missed call into the conversation: one line, however many times it is told
- `v2/messaging-protocol/key-packages-publish-claim-low.json`: Ben's phone publishes key packages; each claim takes one; when one is left the phone is told, and the last is reused
- `v2/messaging-protocol/lease-ran-out-asks-again.json`: A day without asking: the next send asks the host once more before it is taken
- `v2/messaging-protocol/new-device-needs-commit.json`: Ben signs in on a new laptop: the conversation's members are asked to add the device, and the laptop is welcomed
- `v2/messaging-protocol/non-member-refused.json`: Dan opens and writes to Ana and Ben's conversation: refused each time, nothing more said, the host counts it
- `v2/messaging-protocol/offline-catch-up.json`: Ben's phone was away while Ana wrote twice: on its return a sync names the conversation, a history since its rev brings both
- `v2/messaging-protocol/open-unknown-key-asks-host-once.json`: The first open of a key asks the host; every later open, by anyone in it, is served from the conversation
- `v2/messaging-protocol/order-and-direct-apart.json`: Ana and Dan reach each other directly: Dan's order page shows the order's conversation only; their direct lines are a page of their own
- `v2/messaging-protocol/pair-revoked-closes.json`: The host closes the pair's conversation: both are told it cannot be written to, sends are refused
- `v2/messaging-protocol/quiet-entry-no-unread.json`: A reaction is a quiet entry: delivered, but not unread, not the list's last line, and no alert
- `v2/messaging-protocol/rate-limited.json`: Thirty sends a minute are taken; the 31st is refused as rate limited and never delivered
- `v2/messaging-protocol/read-receipt-and-device-sync.json`: Ben reads on his laptop: Ana sees the receipt, Ben's phone clears its unread at once, the host is told
- `v2/messaging-protocol/redact-erases-sealed.json`: Ben redacts a message with a file: the service erases its key frame, its sealed content and its file; only a tombstone stays
- `v2/messaging-protocol/redact-own-message.json`: Ana redacts her message: its ciphertext goes, a tombstone keeps its place, Ben is told; Ben cannot redact hers
- `v2/messaging-protocol/same-clientId-twice.json`: A send retried with the same clientId is the same message: saved once, no sequence number spent
- `v2/messaging-protocol/sealed-and-key-frame.json`: An application entry is two parts: the key frame (an MLS message) and the sealed content, which is the history; one without the other is not taken
- `v2/messaging-protocol/send-ack-deliver.json`: Ana writes to Ben: acknowledged with its sequence, delivered to Ben and told to the host as metadata
- `v2/messaging-protocol/send-waits-for-removal-commit.json`: Cara is removed: until a member's device commits her removal, nothing can be sent; then it can, and nothing is sealed to her
- `v2/messaging-protocol/two-conversations-merged.json`: Two conversations merged by time on one page: Ben's order with Ana and their direct one; Ana's page also shows her other order with Ben; a send goes to the order's
- `v2/messaging-protocol/two-devices-echo.json`: Ana writes from her laptop: her phone gets it too, with its clientId; Ben gets it without
- `v2/messaging-protocol/typing-lapses.json`: Ana types: Ben sees it, and it lapses after 5 s without another; Ana is not told of her own
- `v2/messaging-protocol/unbound-socket-refused.json`: A socket the key directory has not bound to a device may read, but not send, publish, upload or report delivery; a bound device publishes for itself only
- `v2/messaging-protocol/welcome-waits-for-offline-device.json`: Ben's laptop is away when it is added: its welcome waits, and is fetched when it comes back
<!-- end generated -->
