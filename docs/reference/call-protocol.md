# The call protocol

What a person's page or phone and the call service say to each other over the socket: ringing,
answering, the WebRTC signals, media changes, captions, small meetings and the call's state. **The
web kit and the phone kits speak it for you**; read this only to write a client of your own or to
follow what the kits do.

- **Transport**: Socket.IO on the service's address. A page connects with its call token and the
  version it speaks (`auth: { token, v: 2 }`, [call-host.md](call-host.md#tokens)) from an origin the
  tenant lists; a phone app opens a session with its own signed request (`v: 2`) and gets the
  socket's address in the answer; a call link's guest connects with the link's ticket and `v: 2`. A
  phone app's vault client (the iPhone kit's `DirectorySocket`) connects with the person's call token
  for the key directory only (`auth: { token, v: 2, keysOnly: true }`, no Origin needed): it is never
  a page (no presence, no calls, no messaging), sends the key directory's hello and then its vault's
  four events on the notes' names (`ai/…`; anything else `refused`), is closed after five minutes at
  most, and goes with its session or its account when the host ends them.
- **Version**: 2, one number for the calls', messaging's and the key directory's events on the socket.
  A socket that says another, or none, is refused before anything is read (`connect_error`, its data
  `{ "code": "protocol", "speaks": [2] }`); a phone's session below it is answered 426 `APP_TOO_OLD`
  with `min` ([versions.md](versions.md#deprecation)). A phone app says the version it speaks when it
  pairs (`calls`).
- **The host's words, not the protocol's**: a call's `context` is the host's own and comes back as
  the host checked it; the relay's time limit (`relayLimit`) is the host's numbers, told with the
  ring and the call's answers; a caption line's speaker is its `from`; a standing notice
  (`call-notice`) is the host's code, and a screen MUST show it while it is on; the host's own word
  to its page is a `host-notice`. Neither the service nor a kit makes a path of the host's site.
- **Loose**: every event's payload may carry fields a reader does not know; it ignores them. A
  payload outside the schema is dropped, never half-handled.
- **Scenarios**: every behaviour is a fixture (`contracts/fixtures/v2/call-protocol/`, in the host kit
  `@essiarab/enigmals-host/fixtures/call-protocol/`): who sends what, in which order, and what each
  window must receive. The service, the web kit and both phone kits replay all of them in their
  tests.

## Every event and scenario

Made from the socket's schemas and the fixtures; see [how](README.md#how-these-documents-are-made).
The fields are the top level of each payload (`?`: optional).

<!-- generated: call-protocol -->
### What a signed-in person's page sends

| Event | Fields |
| :--- | :--- |
| `call-user` | `to` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`), `reach?` `"direct"`, `"restricted"`, `"blocked"`, `offer` object, `e2e?` object, `context?` object or null, `codec?` object, `early?` boolean, `media?` `"audio"`, `"video"` |
| `answer-call` | `to` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`), `answer` object, `e2e?` object, `codec?` object |
| `call-early-answer` | `to` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`), `answer` object, `e2e?` object, `codec?` object |
| `ice-candidate` | `to` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`), `candidate` object |
| `renegotiate-call` | `to` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`), `offer` object, `e2e?` object, `fresh?` boolean, `codec?` object |
| `renegotiate-answer` | `to` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`), `answer` object, `e2e?` object, `codec?` object |
| `hang-up` | `to` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`), `reason?` `"inactive"`, `"relay-limit"`, `"connection-lost"`, `"media-failed"`, `"connect-failed"`, `"no-path"`, `decline?` boolean, `unanswered?` boolean |
| `call-media` | `to` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`), `mic` boolean, `camera` boolean, `screen?` boolean, `noDevices?` boolean, `away?` boolean, `hold?` boolean |
| `call-quality` | `to` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`), `audioOnly` boolean, `auto?` boolean, `rev?` integer (0 to 1000000) |
| `call-network` | `to` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) |
| `call-resync` | `to` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) |
| `call-alive` | `to` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) |
| `call-video` | `to` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`), `step` `"keyframe"`, `"lower"`, `"raise"`, `"codec"`, `use?` `"vp9"`, `"h264"` |
| `call-video-recovery` | `call` `"pair"`, `"mesh"`, `"sfu"`, `event` `"freeze"`, `"recovered"`, `"exhausted"`, `"raise"`, `"nostart"`, `"gaveup"`, `"started"`, `"keyframe"`, `"lower"`, `"codec"`, `"ice"`, `"rebuild"`, `codec` `"vp9"`, `"h264"`, `"vp8"`, `"av1"`, `"unknown"`, `after?` `"none"`, `"keyframe"`, `"lower"`, `"codec"`, `"ice"`, `"rebuild"`, `ms?` integer (0 to 3600000), `episode?` `"start"`, `path?` `"direct"`, `"relay"` |
| `call-heartbeat` | `to` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`), `callId` string (1 to 100 characters) |
| `call-media-alive` | `to` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`), `callId` string (1 to 100 characters) |
| `call-state` | none |
| `call-shell-ask` | `callId` string (1 to 100 characters), `ask` `"captions-on"`, `"captions-off"` |
| `call-relay` | `relayed` boolean, `trial?` boolean, `links?` integer (0 to 3), `turn?` boolean, `turnLinks?` integer (0 to 3), `callId?` string (1 to 100 characters) or null |
| `call-setup` | `side` `"caller"`, `"callee"`, `connectMs` integer (0 to 120000), `mediaMs` integer (0 to 120000) or null, `relayed` any, `relayedAfter?` any, `ready?` boolean, `codec?` `"vp9"`, `"h264"`, `"vp8"`, `"av1"`, `"other"`, `"none"`, `encoder?` string (at most 100 characters) or null, `hardware?` any, `predicted?` `"direct"`, `"relay"`, `"unknown"` |
| `call-failed` | `side` `"caller"`, `"callee"`, `local` string (at most 30 characters, matching `^(none\|(host\|srflx\|prflx\|relay)(\+(srflx\|prflx\|relay)){0,3})$`), `remote` string (at most 30 characters, matching `^(none\|(host\|srflx\|prflx\|relay)(\+(srflx\|prflx\|relay)){0,3})$`), `state` `"none"`, `"new"`, `"checking"`, `"connected"`, `"completed"`, `"disconnected"`, `"failed"`, `"closed"`, `ms?` integer (0 to 600000) |
| `call-reach` | `reach` `"direct"`, `"restricted"`, `"blocked"`, `net?` `"wifi"`, `"cellular"`, `"wired"`, `"other"`, `device?` string (matching `^[A-Za-z0-9_-]{8,64}$`) |
| `call-reach-of` | `peers` list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (1 to 12 items) |
| `live-spoken-line` | `to?` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null, `callId?` string (1 to 100 characters) or null, `text` string (at most 2000 characters) |
| `call-ai` | `to?` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null, `callId?` string (1 to 100 characters) or null, `feature` `"transcript"`, `on` boolean |
| `call-ai-consent` | `to?` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null, `callId?` string (1 to 100 characters) or null, `feature` `"transcript"`, `"captions"`, `allow` boolean |
| `ai-usage` | `m` `"capability"`, `capability` `"captions"`, `"translate"`, `"summary"`, `"search"`, `"assist"`, `platform` `"web"`, `"ios"`, `"android"`, `state` `"ready"`, `"downloadable"`, `"downloading"`, `"off"`, `reason?` `"no-runner"`, `"language"`, `"device"`, `"storage"`, `"os-setting"`, `"policy"`, `"background"`, `"thermal"`, `"slow"`, `"failed"`, `"refused"`, `runner` `"whisper-small"`, `"whisper-turbo"`, `"index"`, `"none"`, `"qwen3-1.7b"`, `"opus-mt"`, `"qwen3-4b"`; or `m?` `"use"`, `capability` `"captions"`, `"translate"`, `"summary"`, `"search"`, `"assist"`, `platform` `"web"`, `"ios"`, `"android"`, `runner` `"whisper-small"`, `"whisper-turbo"`, `"index"`, `"none"`, `"qwen3-1.7b"`, `"opus-mt"`, `"qwen3-4b"`, `kind` `"pair"`, `"meeting"`, `"room"`, `"chat"`, `event` `"started"`, `"finished"`, `"stopped"`, `"failed"`, `reason?` `"no-runner"`, `"language"`, `"device"`, `"storage"`, `"os-setting"`, `"policy"`, `"background"`, `"thermal"`, `"slow"`, `"failed"`, `"refused"`, `lang` `"en"`, `"de"`, `"fr"`, `"nl"`, `"fi"`, `"ar"`, `"other"`; or `m` `"prepare"`, `runner` `"whisper-small"`, `"whisper-turbo"`, `"index"`, `"none"`, `"qwen3-1.7b"`, `"opus-mt"`, `"qwen3-4b"`, `seconds` `1`, `2`, `5`, `10`, `20`, `30`, `60`, `120`, `300`, `600`, `1200`, `1800`; or `m` `"lag"`, `runner` `"whisper-small"`, `"whisper-turbo"`, `"index"`, `"none"`, `"qwen3-1.7b"`, `"opus-mt"`, `"qwen3-4b"`, `mode` `"heard"`, `"own"`, `seconds` `0.25`, `0.5`, `1`, `2`, `3`, `4`, `6`, `8`, `12`, `20`; or `m` `"summary"`, `runner` `"whisper-small"`, `"whisper-turbo"`, `"index"`, `"none"`, `"qwen3-1.7b"`, `"opus-mt"`, `"qwen3-4b"`, `seconds` `5`, `10`, `20`, `30`, `60`, `120`, `300`, `600` |
| `caption-translation` | `to` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `on` boolean |
| `caption-status` | `to` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `state` `"unsupported"`, `"stopped"` |
| `captions-shown` | `to?` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null, `callId?` string (1 to 100 characters) or null, `on` boolean |
| `meeting-start` | `groupId?` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null, `peerId?` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null, `invite?` list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 3 items) |
| `meeting-invite` | `callId` string (1 to 100 characters), `userId` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) |
| `meeting-ask` | `callId` string (1 to 100 characters) |
| `group-call:state` | `groupId` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) |
| `meeting-join` | `callId` string (1 to 100 characters) |
| `meeting-leave` | `callId` string (1 to 100 characters), `reason?` `"hang-up"`, `"inactive"`, `"relay-limit"`, `"connection-lost"`, `decline?` boolean |
| `meeting-end` | `callId` string (1 to 100 characters), `reason` `"relay-limit"` |
| `meeting-heartbeat` | `callId` string (1 to 100 characters) |
| `meeting-chat` | `callId` string (1 to 100 characters), `text` string (1 to 1000 characters) |
| `meeting-signal` | `callId` string (1 to 100 characters), `to?` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null, `kind` `"offer"`, `"answer"`, `"candidate"`, `"restart"`, `"restart-answer"`, `"media"`, `"alive"`, `"network"`, `"reaction"`, `"video"`, `description?` object, `e2e?` object, `candidate?` object, `mic?` boolean, `camera?` boolean, `hand?` boolean, `screen?` boolean, `step?` `"keyframe"`, `"lower"`, `"raise"`, `"codec"`, `"rebuild"`, `use?` `"vp9"`, `"h264"`, `reaction?` `"like"`, `"heart"`, `"applause"`, `"laugh"`, `"surprise"`, `codec?` object |
| `visibility` | boolean |
| `presence:idle` | boolean |
| `presence:of` | `ids` list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (1 to 200 items) |
| `presence:choose` | `mode` `"available"`, `"busy"`, `"hidden"`, `until?` integer (0 or more) or null |
| `phone:pair` | `endpoint?` string (1 to 2000 characters, matching `^https:\/\/`) |
| `phone:people-token` | `token` string (32 to 4096 characters, matching `^[A-Za-z0-9_:-]+$`) |
| `quiet:get` | none |
| `quiet:set` | `enabled` boolean, `start` integer (0 to 1439), `end` integer (0 to 1439), `timeZone` string (1 to 64 characters) |

### What a call link's guest sends

| Event | Fields |
| :--- | :--- |
| `call-user` | `to` `"host"`, `reach?` `"direct"`, `"restricted"`, `"blocked"`, `offer` object, `e2e?` object, `context?` object or null, `codec?` object, `early?` boolean, `media?` `"audio"`, `"video"` |
| `ice-candidate` | `to` `"host"`, `candidate` object |
| `renegotiate-call` | `to` `"host"`, `offer` object, `e2e?` object, `fresh?` boolean, `codec?` object |
| `renegotiate-answer` | `to` `"host"`, `answer` object, `e2e?` object, `codec?` object |
| `hang-up` | `to` `"host"`, `reason?` `"inactive"`, `"relay-limit"`, `"connection-lost"`, `"media-failed"`, `"connect-failed"`, `"no-path"`, `decline?` boolean, `unanswered?` boolean |
| `call-media` | `to` `"host"`, `mic` boolean, `camera` boolean, `screen?` boolean, `noDevices?` boolean, `away?` boolean, `hold?` boolean |
| `call-quality` | `to` `"host"`, `audioOnly` boolean, `auto?` boolean, `rev?` integer (0 to 1000000) |
| `call-network` | `to` `"host"` |
| `call-resync` | `to` `"host"` |
| `call-alive` | `to` `"host"` |
| `call-video` | `to` `"host"`, `step` `"keyframe"`, `"lower"`, `"raise"`, `"codec"`, `use?` `"vp9"`, `"h264"` |
| `call-video-recovery` | `call` `"pair"`, `"mesh"`, `"sfu"`, `event` `"freeze"`, `"recovered"`, `"exhausted"`, `"raise"`, `"nostart"`, `"gaveup"`, `"started"`, `"keyframe"`, `"lower"`, `"codec"`, `"ice"`, `"rebuild"`, `codec` `"vp9"`, `"h264"`, `"vp8"`, `"av1"`, `"unknown"`, `after?` `"none"`, `"keyframe"`, `"lower"`, `"codec"`, `"ice"`, `"rebuild"`, `ms?` integer (0 to 3600000), `episode?` `"start"`, `path?` `"direct"`, `"relay"` |
| `call-heartbeat` | `to` `"host"`, `callId` string (1 to 100 characters) |
| `call-relay` | `relayed` boolean, `trial?` boolean, `links?` integer (0 to 3), `turn?` boolean, `turnLinks?` integer (0 to 3), `callId?` string (1 to 100 characters) or null |
| `call-setup` | `side` `"caller"`, `"callee"`, `connectMs` integer (0 to 120000), `mediaMs` integer (0 to 120000) or null, `relayed` any, `relayedAfter?` any, `ready?` boolean, `codec?` `"vp9"`, `"h264"`, `"vp8"`, `"av1"`, `"other"`, `"none"`, `encoder?` string (at most 100 characters) or null, `hardware?` any, `predicted?` `"direct"`, `"relay"`, `"unknown"` |
| `call-failed` | `side` `"caller"`, `"callee"`, `local` string (at most 30 characters, matching `^(none\|(host\|srflx\|prflx\|relay)(\+(srflx\|prflx\|relay)){0,3})$`), `remote` string (at most 30 characters, matching `^(none\|(host\|srflx\|prflx\|relay)(\+(srflx\|prflx\|relay)){0,3})$`), `state` `"none"`, `"new"`, `"checking"`, `"connected"`, `"completed"`, `"disconnected"`, `"failed"`, `"closed"`, `ms?` integer (0 to 600000) |

### What the service sends that version 2 changed or added

| Event | Fields |
| :--- | :--- |
| `call-joined` | `peerId` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`), `callId` string (1 to 100 characters), `since` integer (0 or more) or null, `rejoin` boolean, `ringsForMs?` integer (0 or more), `relayLimit` object or null |
| `incoming-call` | `from` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`), `offer` object, `e2e?` object, `callId` string (1 to 100 characters), `media` `"audio"`, `"video"`, `context` object or null, `relayLimit` object or null, `codec?` object, `early?` boolean, `rejoin?` boolean, `again?` boolean, `guest?` object, `app?` `"ios"`, `"android"` |
| `call-missed` | `from` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`), `context` object or null, `name` string (at most 200 characters) or null, `guest?` boolean |
| `call-state` | `callId` string (1 to 100 characters), `peerId` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) or `""`, `since` integer (0 or more) or null, `sid` string (at most 100 characters) or null, `meeting?` boolean, `notices?` list of object (at most 4 items) |
| `live-spoken-line` | `from` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`), `callId?` string (1 to 100 characters), `text` string (at most 2000 characters) |
| `call-ai` | `from` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`), `callId?` string (1 to 100 characters), `feature` `"transcript"`, `on` boolean |
| `call-ai-consent` | `from` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`), `callId?` string (1 to 100 characters), `feature` `"transcript"`, `"captions"`, `allow` boolean |
| `call-notice` | `from` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`), `code` string (matching `^[a-z0-9-]{1,40}$`), `on` boolean, `text?` string (1 to 200 characters) |
| `host-notice` | `code` string (matching `^[a-z0-9-]{1,40}$`), `data` object |
| `presence:status` | `id` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `s` `"online"`, `"away"`, `"busy"`, `"in_call"`, `"offline"`, `u?` integer (0 or more), `unsaid?` `true` |
| `presence:own` | `mode` `"available"`, `"busy"`, `"hidden"`, `until` integer (0 or more) or null |
| `phone:checks` | `dev` string (1 to 100 characters) |
| `meeting-upgraded` | `callId` string (1 to 100 characters), `groupId` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null, `relayLimit` object or null, `people` list of object (at most 4 items), `from` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) |
| `meeting-people` | `callId` string (1 to 100 characters), `groupId` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null, `relayLimit` object or null, `people` list of object (at most 4 items) |
| `meeting-asked` | `callId` string (1 to 100 characters), `user` object |
| `meeting-admitted` | `callId` string (1 to 100 characters) |
| `meeting-ask-over` | `callId` string (1 to 100 characters), `userId` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `reason` `"no-answer"`, `"full"`, `"ended"` |
| `group-call` | `groupId` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), `callId` string (1 to 100 characters), `people` integer (0 to 4), `live` boolean |

Acknowledged:

| Event | Acknowledgement |
| :--- | :--- |
| `presence:of` | `on` boolean, `statuses` object |
| `presence:choose` | `ok` `true`, `own` object; or `ok` `false`, `code` `"not_enabled"`, `"rate_limited"`, `"invalid"`, `"unavailable"` |
| `phone:pair` | `ok` `true`, `code` string (matching `^[A-Za-z0-9_-]{43}$`), `expiresInS` integer (1 or more); or `ok` `false`, `code` `"not_enabled"`, `"rate_limited"`, `"unavailable"`, `"calls_held"` |
| `quiet:get` | `ok` `true`, `quiet` object, `until` integer (0 or more) or null; or `ok` `false`, `code` `"not_enabled"`, `"rate_limited"`, `"invalid"`, `"unavailable"` |
| `quiet:set` | `ok` `true`, `quiet` object, `until` integer (0 or more) or null; or `ok` `false`, `code` `"not_enabled"`, `"rate_limited"`, `"invalid"`, `"unavailable"` |
| `phone:people-token` | `ok` `true`, `token` string (matching `^[A-Za-z0-9_-]{43}$`); or `ok` `false`, `code` `"not_enabled"`, `"not_found"`, `"calls_held"` |
| `meeting-start` | `ok` `true`, `callId` string (1 to 100 characters), `groupId` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null, `relayLimit` object or null, `people` list of object (at most 4 items); or `ok` `false` |
| `meeting-join` | `ok` `true`, `callId` string (1 to 100 characters), `groupId` id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null, `relayLimit` object or null, `people` list of object (at most 4 items), `rejoined?` boolean; or `ok` `false` |
| `meeting-ask` | `ok` `true`; or `ok` `false`, `code?` `"full"`, `"asked"`, `"not_found"`, `"calls_held"` |
| `group-call:state` | `ok` `true`, `call` object or null; or `ok` `false` |

### A phone's session (`POST /api/calls/native/session`)

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `token` | string (32 to 4096 characters, matching `^[A-Za-z0-9_:-]+$`) | yes |
| `v` | integer (0 to 1000) | yes |
| `ts` | integer (0 or more) | yes |
| `nonce` | string (matching `^[A-Za-z0-9_-]{16,64}$`) | yes |
| `sig` | string (1 to 200 characters) | yes |
| `ticket` | string (1 to 400 characters) | no |
| `code` | string (1 to 64 characters) | no |
| `handle` | string (1 to 200 characters) | no |
| `callId` | string (1 to 100 characters) | no |
| `media` | `"audio"`, `"video"` | no |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `token` | string (1 characters or more) | yes |
| `expiresInS` | integer (1 or more) | yes |
| `iceServers` | list of object (at most 20 items) | yes |
| `iceServers[].urls` | string or list of string | yes |
| `videoCodec` | `"auto"`, `"h264"`, `"vp9"` | yes |
| `language` | string (2 to 35 characters) | yes |
| `call` | object | yes |
| `call.callId` | string (1 to 100 characters) or null | yes |
| `call.peerId` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) or `""` | yes |
| `call.name` | string (at most 200 characters) or null | yes |
| `call.media` | `"audio"`, `"video"` or null | yes |
| `call.context` | object or null | yes |
| `call.path` | string (1 to 500 characters) or null | yes |
| `call.handle` | string (at most 200 characters) or null | yes |
| `call.relayLimit` | object or null | yes |
| `call.relayLimit.warnS` | integer (0 to 86400) | yes |
| `call.relayLimit.limitS` | integer (60 to 86400) | yes |
| `call.meeting` | `true` | no |
| `call.peerReach` | `"direct"`, `"restricted"`, `"blocked"` | no |
| `ring` | object or null | yes |
| `ring.from` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) | yes |
| `ring.offer` | object | yes |
| `ring.offer.type` | `"offer"`, `"answer"`, `"pranswer"`, `"rollback"` | yes |
| `ring.offer.sdp` | string (at most 100000 characters) | no |
| `ring.e2e` | object | no |
| `ring.callId` | string (1 to 100 characters) | yes |
| `ring.media` | `"audio"`, `"video"` | yes |
| `ring.context` | object or null | yes |
| `ring.relayLimit` | object or null | yes |
| `ring.relayLimit.warnS` | integer (0 to 86400) | yes |
| `ring.relayLimit.limitS` | integer (60 to 86400) | yes |
| `ring.codec` | object | no |
| `ring.codec.apple` | boolean | yes |
| `ring.codec.vp9` | object | no |
| `ring.codec.vp9.smooth` | boolean | yes |
| `ring.codec.vp9.efficient` | boolean | yes |
| `ring.codec.vp9.decodes` | boolean | yes |
| `ring.codec.h264` | object | no |
| `ring.codec.h264.smooth` | boolean | yes |
| `ring.codec.h264.efficient` | boolean | yes |
| `ring.codec.h264.decodes` | boolean | yes |
| `ring.codec.use` | `"vp9"`, `"h264"` | no |
| `ring.early` | boolean | no |
| `ring.rejoin` | boolean | no |
| `ring.again` | boolean | no |
| `ring.guest` | object | no |
| `ring.guest.name` | string (1 to 60 characters) | yes |
| `ring.app` | `"ios"`, `"android"` | no |
| `signal` | object | no |
| `signal.url` | string (1 to 2000 characters) | yes |

Below the service's minimum (426):

| Field | Type | Required |
| :--- | :--- | :--- |
| `msg` | string (1 to 200 characters) | yes |
| `code` | `"APP_TOO_OLD"` | yes |
| `min` | `2` | yes |

### Scenarios (37)

- `v2/call-protocol/answer-lost.json`: The callee answered here after another of its devices: told the call moved, it lets go quietly
- `v2/call-protocol/answered-elsewhere.json`: Answered on another device of the callee: this window stops ringing, answers nothing and hangs nothing up
- `v2/call-protocol/busy.json`: The person rung is in another call: the caller is told so; they get a missed call
- `v2/call-protocol/call-notice.json`: A standing notice of the host's: on, told again to a window that connects during the call, off, gone with the call; a code the call's policy does not list reaches nobody
- `v2/call-protocol/call-state-ask.json`: A page asks what call its person is in: with nothing, or with an empty object (as the web kit of 0.20.0 and the phones' kits ask), answered alike
- `v2/call-protocol/captions.json`: Captions: off at the start; one side turns them on, both sides then caption their speech; a translated line; a side that cannot
- `v2/call-protocol/connection-lost.json`: A lost connection not back within 10 s: the call ends on both sides with the reason (one back by 9.9 s goes on)
- `v2/call-protocol/context-kept.json`: A call's context: asked with what the page has, corrected by the host, and the host's given unchanged to the ring, the missed call, the phone's session and the events
- `v2/call-protocol/declined-elsewhere.json`: A ring declined on one device of the person rung: their other browser and their phone stop ringing at once, answer nothing and hang nothing up
- `v2/call-protocol/declined.json`: A ring declined: the caller is told it was declined, nobody sends another hang-up
- `v2/call-protocol/group-call-ask-no-answer.json`: Nobody answers Dan's ask to join: it lapses after 30 s at a heartbeat of the call, he may ask once more, and not a third time
- `v2/call-protocol/group-call-ask-to-join.json`: Dan, a member who was not picked, asks to join while a seat is free; Ana adds him with one tap and his page joins at once, nothing rings
- `v2/call-protocol/group-call-no-pick-refused.json`: A call from a group of more than four that picks nobody is refused (`pick`): nobody rings, not the first members of the list
- `v2/call-protocol/group-call-pick.json`: A call from a group of more than four (60 members): Ana picks Ben and Cara, only they ring; Dan, not picked, sees the call's state and no ring
- `v2/call-protocol/group-of-four-rings-all.json`: A call from a group of four rings the three others, as before: the pick is not read, and no bubble is told
- `v2/call-protocol/guest-call.json`: A "Call me" link's guest rings its host: the host's side answers the guest id as a person's
- `v2/call-protocol/hold.json`: The callee's phone takes a GSM call: its call is held (no audio, the connection and the heartbeat kept); the browser shows it and ends nothing
- `v2/call-protocol/host-notice.json`: The host's own word to its own page: a host-notice to every page of the person, none to a phone's call socket
- `v2/call-protocol/media-alive.json`: While a call's connection is up, each engine says so to the server every 5 s (call-media-alive, added in 0.8.2): the server keeps the call while the other side's window is gone (an app in the background) as long as the media go on
- `v2/call-protocol/network-change.json`: The callee's network changed: it asks, the caller offers the restart at once
- `v2/call-protocol/no-path.json`: Nobody makes a locator the host did not give: a meeting's session says meeting and no path, a call whose host gave none names none, and the app opens by kind
- `v2/call-protocol/pointer.json`: The pointer on a shared screen: the viewer asks over the data channel <tenant>-pointer (id 7), the sharer declines
- `v2/call-protocol/presence.json`: Presence on two pages: each says it is on screen, a list asks a person's status and is told its changes (away, then busy with no end), the person is told their own standing
- `v2/call-protocol/protocol-refused.json`: A connection that is not of version 2 is refused before anything is read: a socket without v, of v 1 or of v 3; a phone's session of v 1 is answered 426
- `v2/call-protocol/recents-callback.json`: A call-back from the phone's Recents: the shell's session is asked with the entry's handle, then the call goes out as any (with app), and a browser answers it as any
- `v2/call-protocol/refused.json`: The caller is in a call on another device: the call is refused
- `v2/call-protocol/rejoin-lost.json`: The other side comes back (a rejoin) and goes again before its new connection is up: not up within 10 s, the call ends with the reason (still on at 9.9 s)
- `v2/call-protocol/rejoin.json`: The caller's call moves to a new window of theirs: a second offer is a rejoin, the old window lets go, nothing rings
- `v2/call-protocol/relay-limit.json`: The relay's time limit is the host's: warned at its warnS, lifted while someone spared is in the meeting the call grew into, back when they leave, the meeting ended at its limitS
- `v2/call-protocol/renegotiation.json`: A lost connection: the caller offers ICE restarts, the callee answers them, the call goes on
- `v2/call-protocol/ring-answer-end.json`: A video call: rung, answered early, live, kept alive, hung up
- `v2/call-protocol/ring-runs-out.json`: Nobody answers: after 60 s the caller gives up with unanswered (a missed call is left), the ring stops
- `v2/call-protocol/screen-share.json`: Screen share: the screen goes on the video sender (no renegotiation) and is told; stopping it puts the camera back
- `v2/call-protocol/upgrade-from-app.json`: The person in the app adds someone (9.6 A): the shell opens the page with ?continue=video&add=1, the page rejoins the call (the shell is told call-moved) and adds from there
- `v2/call-protocol/upgrade-in-front.json`: The browser side adds someone while the callee's app is in front (9.6 B): the shell hands its place to its page, which the app opens for the meeting by its id; the caller's first link stays
- `v2/call-protocol/upgrade-locked.json`: The browser side adds someone while the callee's phone is locked (9.6 C): the shell holds the callee's place in the meeting and stays on the first link; the page takes over when the app opens
- `v2/call-protocol/voice-call.json`: A voice call: rung as voice, answered as voice, the camera off on both sides
<!-- end generated -->
