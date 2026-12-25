# The calls' host interface

What the call service and your app's server say to each other. Three parts: the **callbacks** the
service asks your server, the **host API** your server asks the service, and the **events** the
service tells your server. A person's page or phone speaks to the service directly (the
[call protocol](call-protocol.md)); this contract is between two servers.

The code of this contract is `@essiarab/enigmals-host/calls/contract` (every message as a
[zod](https://zod.dev) schema), its cases are `@essiarab/enigmals-host/fixtures/call-host/` and
[the host check](host-check.md) asks your server every one of them. Version rules:
[versions.md](versions.md).

<!-- generated: call-host-version -->
This is version 2.9 (a host of 2.0 or 2.1 or 2.2 or 2.3 or 2.4 or 2.5 or 2.6 or 2.7 or 2.8 is still served: a minor version only adds). Every message says `v: 2`.
<!-- end generated -->

2.2's pair rooms ask your `room` callback with `kind: 'pair'` only once the service's operator has
switched pair rooms on for your tenant (they are off by default, so a host of 2.0 or 2.1 is never
asked it). Refuse a `kind` you do not know.

## Tokens

Three kinds of token, all JSON Web Tokens signed with HS256 under your tenant's secret, issued in
your tenant's name (`iss` is the tenant id) and told apart by their audience (`aud`). A token must
say when it was made and when it ends (`iat`, `exp`) and may not live longer than its kind; a
minute of clock difference is allowed. The host kit makes and checks them
(`@essiarab/enigmals-host/calls/tokens`):

| Kind | `aud` | Made by | Lives | Used for | Host kit |
| :--- | :--- | :--- | :--- | :--- | :--- |
| Call token | `call` | your server, for a signed-in person (`sub`: their id; `sid`: their session) | 1 hour at most | the person's page connects to the service with it (beside `v: 2`); the service takes it only from a page served from an origin your tenant lists | `signCallToken(tenant, { user, sid })` |
| Host token | `call-host` | the service | 60 seconds | the service asking your callbacks (`Authorization: Bearer`) | `verifyHostToken(tenants, token)` |
| Admin token | `call-admin` | your server | 60 seconds | your server asking the service's host API (`Authorization: Bearer`) | `signAdminToken(tenant)` |

`tenant` is `{ id, secret }`; `tenants` is `{ get(id) }`, which answers your tenant's record for
your id and `null` for any other. While a secret is being replaced, give the record a
`previousSecret` too: tokens under either are taken.

## The callbacks: the service asks your server

`POST <your door>/internal/call-host/v2/<name>`, a JSON body, the host token in
`Authorization: Bearer`. Your door is an address on your internal network that the service can
reach (the tenant's `_HOST` setting); never serve `/internal/` to the public internet.

- **Check the token** on every request (`verifyHostToken`); refuse anything else with a 401.
- **Answer within 2 seconds**, HTTP 200 and a JSON answer. The service tries once more when the
  connection fails, never after a time-out or an answer: your callbacks may run twice for one
  question, so keep them free of side effects.
- **None** is a 404 for `device` (a phone you do not know), `members`, `room` and `presence`; a host
  that does not serve `members`, `room` or `presence` answers 404 for them too, and the service then
  does without (no group calls on the service, no rooms, presence off for your people: a page's
  question answers `on: false`).
- An answer outside the contract fails the call it was for, as a failure of your server.

`createDoor({ area: 'calls', tenants, tenant, answers, logger })` of `@essiarab/enigmals-host/door`
(from 0.16.0) does all of this but the answers: you give each callback's answer, it gives
`answer(name, authorization, body)` (`{ status, body }`) for your route under this path.

`authorize` is the one that matters most: it is asked once for every new call (and for each person
added to a call that grows), and its answer is the service's whole knowledge of who may call whom.
A refused person is `{ "id": "...", "allow": false }` and nothing more, whatever the reason.
Your answer also carries what the call plane applies without knowing why: the `context` you checked
(kept with the call and given back unchanged in every event), the relay's time limit
(`policy.relayLimit`, your numbers, or `null`; it holds while nobody in the call is `relayExempt`),
the standing notices you may turn on in this call (`policy.notices`), and whether caption lines are
kept (`policy.keepCaptions`: they come to you as `caption.line` events, their speaker being `from`).
`path` and `peerPath` are your locators, handed to the apps unchanged; the service makes none.

The phones you list in `devices` and answer `device` with are your rows. What they must hold as the
service reads them is in `@essiarab/enigmals-host/calls/devices` (from 0.18.0): `normalizeCallKey`
(a call key's kept form: standard base64 of a P-256 SubjectPublicKeyInfo, or `null`), `deviceTag`
(the tag a page and the service name a phone by: HMAC-SHA256 of `device-tag:<row id>` under your
tenant's stable key, 16 characters of base64url), `PROTOCOL` and `MIN_PROTOCOL` (the call protocol
a phone's app speaks, and the oldest taken), the call checklist (`REQUIRED`, `CHECK_ITEMS`,
`checklistOf`, the web kit's names) and `blocked`, `capable` and `outdated` of a row
(`{ callKey, calls, missing }`): `native` is `capable` and your own rollout rule.

## The host API: your server asks the service

`<method> <the service>/internal/call/v2/<name>`, with an admin token in `Authorization: Bearer`.
A `GET` carries its fields in the query string, a `POST` or `PUT` as a JSON body; `users/export` and
`users/delete` carry the person's id in the path. `createApiClient({ url, token })` of
`@essiarab/enigmals-host/calls/client` (from 0.16.0) asks it so, checks the request first, tries
once more after a connection error (never after a time-out), and rejects a refusal with its HTTP
`status` and `refusal`, the `error` word below. Use it when something changes on your side that
the service must act on: a session ended (`sessions/end`), an account suspended or deleted
(`users/shut`, `users/delete`), two people who may no longer reach each other (`pairs/revoke`), a
phone forgotten (`devices/forget`). Each answers once it is done on every copy of the service.

`notices` sends a person a notice: with `call`, a standing notice about the other side of the call
they are in (`call-notice`: a call screen shows it while it is on; only for a code your `authorize`
answer listed; `text`, in the reader's language, for any code but `assistant`, which the kits word
themselves); without, your own word to the person's pages (`host-notice`, its `data` yours, at most
2,048 bytes as JSON, for a code of your tenant's own list). From 2.1, that word goes to many people
at once: exactly one of `user` and `users` (1 to 500 ids, each once; `users` only with `data`).
`sent` says how many of their connections it reached, and (2.1) `shown` which of the people have a
page on screen, so a push "when away" goes to the others with no second question. Past
`CALLS_NOTICES_PER_MINUTE` calls of your own word in a minute (1,200 when the operator does not say),
the service answers `429 { "error": "too-many" }`: drop that notice (it is best effort) and let your
pages read again when they reconnect.

`status` also says your tenant's own status (`tenant.status`: `pending`, `active` or
`suspended`). While your tenant is suspended, every call but `status`, `usage`, `users/export` and
`users/delete` answers `403 { "error": "tenant-suspended" }` (`REFUSALS`, `WHILE_SUSPENDED` in the
contract): you can still answer your people's export and deletion requests and read your usage. The
event `tenant.status` tells you when the status changes. The other refusal is `notices`'
`429 { "error": "too-many" }` (2.1, above).

## The events: the service tells your server

One stream of events per tenant, in the service's Redis: `cs:ev:<tenant>`, about 10,000 entries
kept. Read it as one consumer group of all your server's processes (`XREADGROUP`, and `XAUTOCLAIM`
for what a stopped process left), so each event is handled once. Each entry's fields are `v`,
`type`, `tenant`, `at` (milliseconds since 1970), `data` (JSON) and `sig`, an HMAC-SHA256 of the
first five under your tenant's secret.

Turn each entry into its event with the host kit: `fromEntry(id, fields, secrets)` of
`@essiarab/enigmals-host/calls/events` answers the envelope `{ v, id, tenant, type, at, data }`, or
`null` for an entry that is not signed under one of `secrets` (your secret, and the one it replaces
while a secret is being changed), is not inside the contract, or is of a type this version of the
kit does not know. Acknowledge a `null` entry and drop it.

`createReader` of `@essiarab/enigmals-host/calls/reader` (from 0.16.0) reads the stream so: the
group, `XREADGROUP`, each entry by `fromEntry`, the acknowledgement, at most five tries of a failed
handler, `tick()` for the claims and the gone consumers; and it removes a `ring.started` or
`call.missed` entry once taken (its Decline ticket and the phones it rang are not kept for days).

Every handler must be **idempotent by the event's id** (or the call's id): an event may come twice,
never be lost.

The host kit holds the rest too (from 0.18.0): `createHostEvents({ checkEvent, store, logger, label })`
of `@essiarab/enigmals-host/events` hands each event to your handlers of its type (`on(type,
handler)`), checked against the contract and taken once by its id (`take(event)` answers `{ taken,
handled }`; `store.setOnce(key, ttlS)` keeps the ids a day, this process's memory without one or
while it fails); `startReader({ area: 'calls', connect, tenant, secrets, take, group })` of
`@essiarab/enigmals-host/readers` starts the reader on the connection `connect()` gives, ticks it
every minute and answers `{ tick, claimStale, stop }`, or `null` where it did not start.

## Ids, contexts, locators

People's, groups' and phones' ids are your own: 1 to 64 characters of `A-Z a-z 0-9 _ -`, never
starting with `guest_`, which is the service's prefix for a call link's guest. A context is a flat
object of yours (at most 8 names, each a string of at most 200 characters or null, at most 512
bytes), and a locator 1 to 500 characters of yours ([the words](README.md#words-you-will-meet)).

**Phones of before version 2.** If your app still has store builds made before version 2, they are
answered 426 for a call of their own and take calls in their page; their pushes, the Decline and the
ring's status by ticket do not change (`@essiarab/enigmals-host/fixtures/old-shell/`). Keep giving a
ring's `peerPath` a path of your site for them: they open it as one.

## Rooms

`room` and the `rooms/*` calls and `room.*` events are HD meetings with a record in the service. A
refused room names your own code in `why`, which the room's page is given. The tables below describe
them as they are today; rooms are being extended.

A pair room (2.2) asks `room` too, at each entry, once your tenant's pair rooms are switched on:
`action: 'join'`, `kind: 'pair'`, the `room` code, the `person` entering and your `context`, and no
`host`. Answer `allow` and the `person` (the name the other side is shown), with no `policy`; or
refuse, with your code in `why`. A pair room has no record in the service: no `rooms/*` call reads
it and no `room.*` event tells of it. `pairs/revoke` takes two people out of every pair room they
share.

## Every callback, call and event

Made from the contract; see [how](README.md#how-these-documents-are-made).

<!-- generated: call-host -->
### Callbacks

| Name | Where | Since |
| :--- | :--- | :--- |
| [`authorize`](#callback-authorize) | POST <host>/internal/call-host/v2/authorize | 2.0 |
| [`device`](#callback-device) | POST <host>/internal/call-host/v2/device | 2.0 |
| [`people`](#callback-people) | POST <host>/internal/call-host/v2/people | 2.0 |
| [`translate`](#callback-translate) | POST <host>/internal/call-host/v2/translate | 2.0 |
| [`members`](#callback-members) | POST <host>/internal/call-host/v2/members | 2.0 |
| [`room`](#callback-room) | POST <host>/internal/call-host/v2/room | 2.0 |
| [`presence`](#callback-presence) | POST <host>/internal/call-host/v2/presence | 2.1 |

#### Callback `authorize`

`POST <host>/internal/call-host/v2/authorize`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `from` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) | yes |
| `to` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (1 to 3 items) | yes |
| `media` | `"audio"`, `"video"` | yes |
| `context` | object or null | no |
| `groupId` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null | no |
| `link` | boolean | no |
| `fromDevice` | string (at most 4096 characters) | no |
| `name` | string (1 to 60 characters) | no |
| `alongside` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 3 items) | no |
| `ring` | `true` | no |

Answer:

| Field | Type | Required | When |
| :--- | :--- | :--- | :--- |
| `v` | `2` | yes |  |
| `from` | object | yes |  |
| `from.id` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) | yes |  |
| `from.name` | string (1 to 200 characters) | yes |  |
| `from.img` | string (at most 2000 characters) or null | yes |  |
| `from.lang` | string (2 to 35 characters) | yes |  |
| `from.relayExempt` | boolean | no |  |
| `from.meetings` | boolean | no |  |
| `from.device` | object or null | no |  |
| `from.device.id` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |  |
| `from.device.platform` | `"ios"`, `"android"` | yes |  |
| `from.device.app` | string (3 to 200 characters) | no |  |
| `from.device.token` | string (1 to 4096 characters) | yes |  |
| `from.device.voipToken` | string (at most 4096 characters) or null | yes |  |
| `from.device.callKey` | string (at most 4096 characters) or null | yes |  |
| `from.device.calls` | integer (0 or more) | yes |  |
| `from.device.session` | string (at most 200 characters) or null | yes |  |
| `from.device.endpoint` | string (at most 2000 characters) or null | yes |  |
| `from.device.native` | boolean | yes |  |
| `to` | list of object (1 to 3 items) | yes |  |
| `to[].id` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes | `allow` is `true` |
| `to[].name` | string (1 to 200 characters) | yes | `allow` is `true` |
| `to[].img` | string (at most 2000 characters) or null | yes | `allow` is `true` |
| `to[].lang` | string (2 to 35 characters) | yes | `allow` is `true` |
| `to[].relayExempt` | boolean | no | `allow` is `true` |
| `to[].meetings` | boolean | no | `allow` is `true` |
| `to[].allow` | `true` | yes | `allow` is `true` |
| `to[].path` | string (1 to 500 characters) or null | yes | `allow` is `true` |
| `to[].peerPath` | string (1 to 500 characters) or null | yes | `allow` is `true` |
| `to[].devices` | list of object (at most 20 items) | no | `allow` is `true` |
| `to[].devices[].id` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes | `allow` is `true` |
| `to[].devices[].platform` | `"ios"`, `"android"` | yes | `allow` is `true` |
| `to[].devices[].app` | string (3 to 200 characters) | no | `allow` is `true` |
| `to[].devices[].token` | string (1 to 4096 characters) | yes | `allow` is `true` |
| `to[].devices[].voipToken` | string (at most 4096 characters) or null | yes | `allow` is `true` |
| `to[].devices[].callKey` | string (at most 4096 characters) or null | yes | `allow` is `true` |
| `to[].devices[].calls` | integer (0 or more) | yes | `allow` is `true` |
| `to[].devices[].session` | string (at most 200 characters) or null | yes | `allow` is `true` |
| `to[].devices[].endpoint` | string (at most 2000 characters) or null | yes | `allow` is `true` |
| `to[].devices[].native` | boolean | yes | `allow` is `true` |
| `to[].onScreen` | boolean | no | `allow` is `true` |
| `to[].callerRef` | id (1 to 64 of `A-Z a-z 0-9 _ -`) | no | `allow` is `true` |
| `to[].conversation` | string (1 to 200 characters) | no | `allow` is `true` |
| `to[].id` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes | `allow` is `false` |
| `to[].allow` | `false` | yes | `allow` is `false` |
| `context` | object or null | yes |  |
| `policy` | object | yes |  |
| `policy.relay` | boolean | yes |  |
| `policy.relayLimit` | object or null | yes |  |
| `policy.relayLimit.warnS` | integer (0 to 86400) | yes |  |
| `policy.relayLimit.limitS` | integer (60 to 86400) | yes |  |
| `policy.notices` | list of string (matching `^[a-z0-9-]{1,40}$`) (at most 4 items) | no |  |
| `policy.keepCaptions` | boolean | yes |  |
| `policy.serverCaptions` | boolean | yes |  |
| `policy.translate` | boolean | yes |  |
| `policy.ringPush` | boolean | no |  |
| `policy.meetingPush` | boolean | no |  |
| `policy.keepLines` | boolean | no |  |
| `policy.screenLine` | boolean | no |  |
| `apart` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 3 items) | no |  |

Cases (23):

- `call-host/authorize-admin.json`: An administrator calls an account they share nothing with: allowed (the host applies its own rights)
- `call-host/authorize-allowed.json`: Ana calls Ben about an order they share: allowed, the callee's phone named, the lines kept, the assistant's notice allowed; Ana spares the call the relay's limit
- `call-host/authorize-alongside.json`: Add someone: Ana, in a call with Ben, rings Cara; nobody in the call is kept apart from Cara
- `call-host/authorize-apart.json`: Add someone: Ana may reach Dan, but Dan blocked Ben, who is in the call: Dan is kept apart and is not brought in
- `call-host/authorize-blocked.json`: A call to someone who blocked the caller (or whom the caller may not reach): refused, and nothing else said about them
- `call-host/authorize-caller-ref.json`: A ring: Ana rings Cara, whose phone may name Ana in the missed call's notification
- `call-host/authorize-context-corrected.json`: Ana's page calls Ben with a context the host corrects: the host keeps the order and drops what it does not let stand
- `call-host/authorize-conversation.json`: A missed call the service notes itself: Cara rings Ana, in the conversation the host names
- `call-host/authorize-group.json`: A group's call of four, or Add someone: each person answered on their own
- `call-host/authorize-guest-named.json`: A "Call me" link's guest rings the link's owner, with the name they typed
- `call-host/authorize-guest.json`: A "Call me" link's guest rings the link's owner: the owner may be rung; the guest is no account of the host
- `call-host/authorize-keep-lines.json`: Ben calls Cara about an order, and the service keeps the call's lines for the host
- `call-host/authorize-meeting-push.json`: Add someone, notified by the service: Ben, in a call with Ana, rings Cara, who is away
- `call-host/authorize-no-context.json`: Cara calls Ana with no context: allowed, live captions on demand, nothing kept, the relay's time limit on for the two
- `call-host/authorize-no-path.json`: Ana calls Ben, and the host names no locator for either side: the service and the kits make none
- `call-host/authorize-notices.json`: Ana calls Ben: the host may turn on two standing notices in this call, its assistant and a supervisor of its own
- `call-host/authorize-phones-kept.json`: Cara rings Ben at a tenant whose record has the service keep its phones: the host names no phone
- `call-host/authorize-relay-exempt.json`: Ana adds Cara to her call with Ben: Cara is spared the relay's limit, so the meeting has none while she is in it
- `call-host/authorize-relay-limit.json`: Ana calls Ben: allowed, the relay's time limit the host's own numbers (a warning at 30 s, the end at 60 s), nobody spared
- `call-host/authorize-ring-push.json`: A ring the service notifies of itself: Ana rings Cara, who is away
- `call-host/authorize-ring.json`: A ring: Ana rings Cara, whose page is on screen at the host's site
- `call-host/authorize-screen-line.json`: A call whose screen shares are written down, as the devices report them (best effort): Lea's guardians read that her screen was shared
- `call-host/authorize-teammate.json`: Ana calls Cara, a colleague of the same team: allowed, a direct conversation

<details><summary>Example: `call-host/authorize-admin.json`</summary>

```json
{
  "request": {
    "v": 2,
    "from": "Eve_0123456789-abcdefghijklmnopqrstuvwxyz-ABCDEFGHIJKLMNOPQRSTUV",
    "to": [
      "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f"
    ],
    "media": "video"
  },
  "answer": {
    "v": 2,
    "from": {
      "id": "Eve_0123456789-abcdefghijklmnopqrstuvwxyz-ABCDEFGHIJKLMNOPQRSTUV",
      "name": "Eve Fixture",
      "img": null,
      "lang": "en",
      "device": null
    },
    "to": [
      {
        "id": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
        "name": "Ben Fixture",
        "img": null,
        "lang": "nl",
        "allow": true,
        "path": "chat/Eve_0123456789-abcdefghijklmnopqrstuvwxyz-ABCDEFGHIJKLMNOPQRSTUV",
        "peerPath": "chat/8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
        "devices": [
          {
            "id": "phone-0042",
            "platform": "ios",
            "app": "com.example.acme",
            "token": "fcm-token-ben-fixture",
            "voipToken": "voip-token-ben-fixture",
            "callKey": "call-key-ben-fixture",
            "calls": 2,
            "session": "session-ben-fixture",
            "endpoint": "https://push.example/ben-fixture-chrome",
            "native": true
          }
        ]
      }
    ],
    "context": null,
    "policy": {
      "relay": true,
      "relayLimit": null,
      "keepCaptions": false,
      "serverCaptions": true,
      "translate": true
    }
  }
}
```

</details>

#### Callback `device`

`POST <host>/internal/call-host/v2/device`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `token` | string (1 to 4096 characters) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `device` | object | yes |
| `device.id` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `device.platform` | `"ios"`, `"android"` | yes |
| `device.app` | string (3 to 200 characters) | no |
| `device.token` | string (1 to 4096 characters) | yes |
| `device.voipToken` | string (at most 4096 characters) or null | yes |
| `device.callKey` | string (at most 4096 characters) or null | yes |
| `device.calls` | integer (0 or more) | yes |
| `device.session` | string (at most 200 characters) or null | yes |
| `device.endpoint` | string (at most 2000 characters) or null | yes |
| `device.native` | boolean | yes |
| `device.userId` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |

Or `null` (over HTTP: a 404 with no body), for none.

Cases (2):

- `call-host/device-known.json`: A phone the service was not told of in the last hour: its row and its account
- `call-host/device-unknown.json`: A phone the host does not know (unpaired, or never paired): 404, null through the port

<details><summary>Example: `call-host/device-known.json`</summary>

```json
{
  "request": {
    "v": 2,
    "token": "fcm-token-ben-fixture"
  },
  "answer": {
    "v": 2,
    "device": {
      "id": "phone-0042",
      "platform": "ios",
      "app": "com.example.acme",
      "token": "fcm-token-ben-fixture",
      "voipToken": "voip-token-ben-fixture",
      "callKey": "call-key-ben-fixture",
      "calls": 2,
      "session": "session-ben-fixture",
      "endpoint": "https://push.example/ben-fixture-chrome",
      "native": true,
      "userId": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f"
    }
  }
}
```

</details>

#### Callback `people`

`POST <host>/internal/call-host/v2/people`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `ids` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (1 to 50 items) | yes |
| `viewer` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | no |
| `avatar` | `true` | no |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `people` | list of object (at most 50 items) | yes |
| `people[].id` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `people[].name` | string (1 to 200 characters) | yes |
| `people[].img` | string (at most 2000 characters) or null | yes |
| `people[].lang` | string (2 to 35 characters) | yes |
| `people[].relayExempt` | boolean | no |
| `people[].meetings` | boolean | no |
| `people[].ringable` | boolean | no |
| `people[].blind` | `true` | no |
| `people[].avatar` | string (at most 65536 characters, matching `^[A-Za-z0-9+/]*={0,2}$`) or null | no |

Cases (4):

- `call-host/people-avatar.json`: Who Cara is on Ben's iPhone's notification: her name as Ben sees her, and her picture
- `call-host/people-not-ringable.json`: A call link's maker who may no longer be rung through it (no longer an admin)
- `call-host/people-viewer.json`: A meeting's people as Ana sees them: Eve chose to be shown blind to people she has not met
- `call-host/people.json`: Name, picture and language of accounts (a link's owner, a meeting's list); an id the host does not know is left out

<details><summary>Example: `call-host/people-avatar.json`</summary>

```json
{
  "request": {
    "v": 2,
    "ids": [
      "1042"
    ],
    "viewer": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "avatar": true
  },
  "answer": {
    "v": 2,
    "people": [
      {
        "id": "1042",
        "name": "Cara Fixture",
        "img": null,
        "lang": "fr",
        "avatar": "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP4z8DwHwAFAAIBteWhtwAAAABJRU5ErkJggg=="
      }
    ]
  }
}
```

</details>

#### Callback `translate`

`POST <host>/internal/call-host/v2/translate`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `callId` | string (1 to 100 characters) | yes |
| `from` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) | yes |
| `to` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) | yes |
| `text` | string (1 to 2000 characters) | yes |
| `fromLang` | string (2 to 35 characters) | yes |
| `toLang` | string (2 to 35 characters) | yes |

Answer:

| Field | Type | Required | When |
| :--- | :--- | :--- | :--- |
| `v` | `2` | yes | `v` is `2` |
| `translation` | string (1 to 4000 characters) | yes | `v` is `2` |
| `language` | string (2 to 35 characters) | yes | `v` is `2` |
| `v` | `2` | yes | `v` is `2` |

Cases (2):

- `call-host/translate-line.json`: A caption line for a reader of another language: translated by the host's own model
- `call-host/translate-none.json`: No translation now (the model is away, a budget is spent): the original stands

<details><summary>Example: `call-host/translate-line.json`</summary>

```json
{
  "request": {
    "v": 2,
    "callId": "call-fixture-1",
    "from": "emp_Ana-01",
    "to": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "text": "Guten Tag, können Sie mich hören?",
    "fromLang": "de",
    "toLang": "nl"
  },
  "answer": {
    "v": 2,
    "translation": "Goedendag, kunt u mij horen?",
    "language": "nl"
  }
}
```

</details>

#### Callback `members`

`POST <host>/internal/call-host/v2/members`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `groupId` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `members` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 256 items) | yes |

Or `null` (over HTTP: a 404 with no body), for none.

Cases (4):

- `call-host/members-four.json`: A team's group of four: Ana's call rings the three others, whoever she picks
- `call-host/members-group.json`: A group's members Ben may ring with its call
- `call-host/members-large.json`: A class's group of 60 members Ana may ring with its call: more than 50 (2.6 answers up to 256); its call rings only the people she picks
- `call-host/members-none.json`: Someone who is no member of the group: nobody to ring

<details><summary>Example: `call-host/members-four.json`</summary>

```json
{
  "request": {
    "v": 2,
    "user": "emp_Ana-01",
    "groupId": "team-4"
  },
  "answer": {
    "v": 2,
    "members": [
      "emp_Ana-01",
      "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
      "1042",
      "a"
    ]
  }
}
```

</details>

#### Callback `room`

`POST <host>/internal/call-host/v2/room`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `action` | `"create"`, `"edit"`, `"invite"`, `"join"`, `"read"` | yes |
| `room` | string (matching `^[A-Za-z0-9_-]{22}$`) or null | yes |
| `kind` | `"hd"`, `"link"`, `"pair"` | yes |
| `host` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | no |
| `context` | object | no |
| `person` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | no |
| `guest` | `true` | no |
| `invite` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 200 items) | no |
| `with` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) (at most 100 items) | no |

Answer:

| Field | Type | Required | When |
| :--- | :--- | :--- | :--- |
| `v` | `2` | yes | `v` is `2`, `allow` is `true` |
| `allow` | `true` | yes | `v` is `2`, `allow` is `true` |
| `person` | object | no | `v` is `2`, `allow` is `true` |
| `person.id` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes | `v` is `2`, `allow` is `true` |
| `person.name` | string (1 to 200 characters) | yes | `v` is `2`, `allow` is `true` |
| `person.img` | string (at most 2000 characters) or null | yes | `v` is `2`, `allow` is `true` |
| `person.lang` | string (2 to 35 characters) | yes | `v` is `2`, `allow` is `true` |
| `person.role` | `"host"`, `"member"` | yes | `v` is `2`, `allow` is `true` |
| `invitable` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 200 items) | no | `v` is `2`, `allow` is `true` |
| `apart` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) (at most 200 items) | no | `v` is `2`, `allow` is `true` |
| `policy` | object | no | `v` is `2`, `allow` is `true` |
| `policy.maxPeople` | integer (2 to 500) | yes | `v` is `2`, `allow` is `true` |
| `policy.maxSenders` | integer (1 to 50) | yes | `v` is `2`, `allow` is `true` |
| `policy.guests` | boolean | yes | `v` is `2`, `allow` is `true` |
| `policy.chat` | boolean | yes | `v` is `2`, `allow` is `true` |
| `policy.ai` | object | yes | `v` is `2`, `allow` is `true` |
| `policy.ai.stt` | boolean | no | `v` is `2`, `allow` is `true` |
| `policy.ai.transcript` | boolean | yes | `v` is `2`, `allow` is `true` |
| `policy.ai.recap` | boolean | yes | `v` is `2`, `allow` is `true` |
| `policy.recording` | `"device"`, `"off"` | yes | `v` is `2`, `allow` is `true` |
| `v` | `2` | yes | `v` is `2`, `allow` is `false` |
| `allow` | `false` | yes | `v` is `2`, `allow` is `false` |
| `why` | string (matching `^[a-z0-9_-]{1,40}$`) | no | `v` is `2`, `allow` is `false` |

Or `null` (over HTTP: a 404 with no body), for none.

Cases (13):

- `call-host/room-create-refused.json`: Ben may not host an HD meeting: refused with the host's own code, which the room's page is given
- `call-host/room-create.json`: Ana, an admin, makes an HD meeting and invites Ben and Dan, who blocked her: Dan is left out
- `call-host/room-edit.json`: Ana edits her meeting and invites Cara too
- `call-host/room-guest.json`: A guest without an account opens the invitation: the room alone is asked
- `call-host/room-invite.json`: Ana invites Cara and Dan from the room: Dan is no one she may reach
- `call-host/room-join-apart.json`: Dan joins an open meeting Ben is in, whom he blocked: the two are kept apart
- `call-host/room-join-host-lost.json`: Ben joins a meeting whose host may no longer host HD meetings
- `call-host/room-join-refused.json`: Cara's account is suspended: she may join no room
- `call-host/room-join.json`: Ben joins while Ana and a guest are in: none is kept apart from him
- `call-host/room-none.json`: A host that opens no rooms answers 404: none
- `call-host/room-pair-join.json`: Ben enters the pair room of a session he and Ana are in: allowed, named by his first name, no policy
- `call-host/room-pair-refused.json`: Cara asks to enter the pair room of a session she is not in: refused, no reason given
- `call-host/room-read.json`: Cara, never in it, reads an ended link meeting's Q&A she signed up for

<details><summary>Example: `call-host/room-create-refused.json`</summary>

```json
{
  "request": {
    "v": 2,
    "action": "create",
    "room": null,
    "kind": "hd",
    "host": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "person": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f"
  },
  "answer": {
    "v": 2,
    "allow": false,
    "why": "hd-not-in-plan"
  }
}
```

</details>

#### Callback `presence`

`POST <host>/internal/call-host/v2/presence`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `ids` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 200 items) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `mode` | `"available"`, `"busy"`, `"hidden"` | no |
| `until` | integer (0 or more) or null | no |
| `see` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 200 items) | yes |
| `unsaid` | boolean | no |

Or `null` (over HTTP: a 404 with no body), for none.

Cases (5):

- `call-host/presence-hidden.json`: Cara chose to hide: she is offline to everyone, and sees nobody's status
- `call-host/presence-standing.json`: Ben's first page connects: his own standing only, Busy until 16:30
- `call-host/presence-unsaid.json`: A family's app: Cara may see Ana, and nothing is said of the other person she asks about
- `call-host/presence-viewer.json`: A page of Ana's asks about Ben, Cara and Dan: she shares her status, and may see Ben and Cara
- `call-host/presence-word-left-out.json`: Ben's first page connects at a tenant whose record has the service keep his choice: the host says whom he sees, not his standing

<details><summary>Example: `call-host/presence-hidden.json`</summary>

```json
{
  "request": {
    "v": 2,
    "user": "1042",
    "ids": [
      "emp_Ana-01"
    ]
  },
  "answer": {
    "v": 2,
    "mode": "hidden",
    "until": null,
    "see": []
  }
}
```

</details>

### Host API

| Name | Where | Since |
| :--- | :--- | :--- |
| [`sessions/end`](#call-sessionsend) | POST /internal/call/v2/sessions/end | 2.0 |
| [`users/shut`](#call-usersshut) | POST /internal/call/v2/users/shut | 2.0 |
| [`pairs/revoke`](#call-pairsrevoke) | POST /internal/call/v2/pairs/revoke | 2.0 |
| [`calls/of`](#call-callsof) | POST /internal/call/v2/calls/of | 2.2 |
| [`push/send`](#call-pushsend) | POST /internal/call/v2/push/send | 2.3 |
| [`quiet/of`](#call-quietof) | POST /internal/call/v2/quiet/of | 2.5 |
| [`quiet`](#call-quiet) | PUT /internal/call/v2/quiet | 2.5 |
| [`devices/forget`](#call-devicesforget) | POST /internal/call/v2/devices/forget | 2.0 |
| [`notices`](#call-notices) | POST /internal/call/v2/notices | 2.0 |
| [`presence/set`](#call-presenceset) | POST /internal/call/v2/presence/set | 2.1 |
| [`presence/refresh`](#call-presencerefresh) | POST /internal/call/v2/presence/refresh | 2.1 |
| [`presence/shown`](#call-presenceshown) | POST /internal/call/v2/presence/shown | 2.1 |
| [`presence/online`](#call-presenceonline) | GET /internal/call/v2/presence/online?<fields> | 2.1 |
| [`settings`](#call-settings) | PUT /internal/call/v2/settings | 2.0 |
| [`settings/read`](#call-settingsread) | GET /internal/call/v2/settings?<fields> | 2.4 |
| [`calls/recent`](#call-callsrecent) | GET /internal/call/v2/calls/recent?<fields> | 2.4 |
| [`calls/transcript`](#call-callstranscript) | GET /internal/call/v2/calls/transcript?<fields> | 2.4 |
| [`calls/transcript/remove`](#call-callstranscriptremove) | POST /internal/call/v2/calls/transcript/remove | 2.4 |
| [`phones`](#call-phones) | PUT /internal/call/v2/phones | 2.5 |
| [`phones/list`](#call-phoneslist) | GET /internal/call/v2/phones?<fields> | 2.5 |
| [`ice`](#call-ice) | POST /internal/call/v2/ice | 2.0 |
| [`users/export`](#call-usersexport) | GET /internal/call/v2/users/<user>/export | 2.0 |
| [`users/delete`](#call-usersdelete) | DELETE /internal/call/v2/users/<user> | 2.0 |
| [`admin/turn`](#call-adminturn) | GET /internal/call/v2/admin/turn?<fields> | 2.0 |
| [`admin/calls`](#call-admincalls) | GET /internal/call/v2/admin/calls?<fields> | 2.0 |
| [`status`](#call-status) | GET /internal/call/v2/status?<fields> | 2.0 |
| [`meetings/people`](#call-meetingspeople) | GET /internal/call/v2/meetings/people?<fields> | 2.0 |
| [`rooms/close`](#call-roomsclose) | POST /internal/call/v2/rooms/close | 2.0 |
| [`rooms/guests`](#call-roomsguests) | POST /internal/call/v2/rooms/guests | 2.0 |
| [`rooms/guests/list`](#call-roomsguestslist) | GET /internal/call/v2/rooms/guests/list?<fields> | 2.0 |
| [`rooms/guests/revoke`](#call-roomsguestsrevoke) | POST /internal/call/v2/rooms/guests/revoke | 2.0 |
| [`rooms/transcript`](#call-roomstranscript) | GET /internal/call/v2/rooms/transcript?<fields> | 2.0 |
| [`rooms/recap`](#call-roomsrecap) | PUT /internal/call/v2/rooms/recap | 2.0 |
| [`usage`](#call-usage) | GET /internal/call/v2/usage?<fields> | 2.0 |

#### Call `sessions/end`

`POST /internal/call/v2/sessions/end`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `sid` | string (1 to 200 characters) | no |
| `keep` | string (1 to 200 characters) | no |
| `at` | integer (0 or more) | no |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `closed` | integer (0 or more) | yes |

Cases (1):

- `call-host/api-sessions-end.json`: A sign-out: that session's call connections closed on every copy, its tokens refused for their remaining life

<details><summary>Example: `call-host/api-sessions-end.json`</summary>

```json
{
  "request": {
    "v": 2,
    "user": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "sid": "session-ben-fixture"
  },
  "answer": {
    "v": 2,
    "closed": 2
  }
}
```

</details>

#### Call `users/shut`

`POST /internal/call/v2/users/shut`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `closed` | integer (0 or more) | yes |

Cases (1):

- `call-host/api-users-shut.json`: A suspension, a ban or a deletion: the person's connections closed, their call ended, their phones forgotten

<details><summary>Example: `call-host/api-users-shut.json`</summary>

```json
{
  "request": {
    "v": 2,
    "user": "a"
  },
  "answer": {
    "v": 2,
    "closed": 1
  }
}
```

</details>

#### Call `pairs/revoke`

`POST /internal/call/v2/pairs/revoke`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `a` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `b` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `rooms` | boolean | no |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `stopped` | boolean | yes |
| `removed` | integer (0 or more) | no |

Cases (2):

- `call-host/api-pairs-revoke-rooms.json`: A block that also takes each out of the rooms the other hosts: Ben's invitation to Ana's meeting and Ana's sign-up to Ben's link meeting
- `call-host/api-pairs-revoke.json`: A block during a call: the call between the two stops relaying

<details><summary>Example: `call-host/api-pairs-revoke-rooms.json`</summary>

```json
{
  "request": {
    "v": 2,
    "a": "emp_Ana-01",
    "b": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "rooms": true
  },
  "answer": {
    "v": 2,
    "stopped": true,
    "removed": 2
  }
}
```

</details>

#### Call `calls/of`

`POST /internal/call/v2/calls/of`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `users` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (1 to 500 items) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `calls` | list of object (at most 500 items) | yes |
| `calls[].user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `calls[].kind` | `"pair"`, `"meeting"`, `"room"` | yes |
| `calls[].call` | string (1 to 100 characters) | yes |
| `calls[].with` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) or null | yes |
| `calls[].answered` | boolean | yes |

Cases (2):

- `call-host/api-calls-of-none.json`: Nobody asked about is in a call
- `call-host/api-calls-of.json`: Before a session's hand-off: Ana and Ben in an answered call together, Cara in an HD room, Dan in a small meeting, a guest's ring to Eve not answered; Fay in none is left out

<details><summary>Example: `call-host/api-calls-of-none.json`</summary>

```json
{
  "request": {
    "v": 2,
    "users": [
      "emp_Ana-01"
    ]
  },
  "answer": {
    "v": 2,
    "calls": []
  }
}
```

</details>

#### Call `push/send`

`POST /internal/call/v2/push/send`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `people` | list of object (1 to 100 items) | yes |
| `people[].user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `people[].title` | string (1 to 120 characters) | yes |
| `people[].body` | string (at most 400 characters) | yes |
| `people[].url` | string (1 to 1000 characters) | no |
| `people[].tag` | string (matching `^[A-Za-z0-9._:-]{1,64}$`) | no |
| `people[].badge` | integer (0 to 99999) | no |
| `people[].urgent` | boolean | no |
| `people[].phone` | object or `false` | no |
| `people[].phone.title` | string (1 to 120 characters) | yes |
| `people[].phone.body` | string (at most 400 characters) | yes |
| `people[].hold` | boolean | no |
| `people[].about` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | no |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `sent` | integer (0 or more) | yes |
| `held` | integer (0 or more) | no |

Cases (4):

- `call-host/api-push-send-hold.json`: A new follower for Ben at night, inside his quiet hours: held for his summary; Cara's goes now
- `call-host/api-push-send-too-many.json`: The tenant's host sent more notifications this minute than the service takes: refused
- `call-host/api-push-send-unavailable.json`: A tenant whose notifications are off: refused
- `call-host/api-push-send.json`: The host's own notifications, in its words, delivered by the service

<details><summary>Example: `call-host/api-push-send-hold.json`</summary>

```json
{
  "request": {
    "v": 2,
    "people": [
      {
        "user": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
        "title": "A new follower",
        "body": "Ana liked your profile",
        "url": "app://people/emp_Ana-01",
        "tag": "follower-emp_Ana-01",
        "hold": true,
        "about": "emp_Ana-01",
        "phone": {
          "title": "Acme",
          "body": "Something new"
        }
      },
      {
        "user": "1042",
        "title": "Your order shipped",
        "body": "Order A-1042 is on its way",
        "url": "app://orders/A-1042",
        "hold": true
      }
    ]
  },
  "answer": {
    "v": 2,
    "sent": 2,
    "held": 1
  }
}
```

</details>

#### Call `quiet/of`

`POST /internal/call/v2/quiet/of`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `users` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (1 to 500 items) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `quiet` | list of object (at most 500 items) | yes |
| `quiet[].user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `quiet[].until` | integer (0 or more) | yes |

Cases (1):

- `call-host/api-quiet-of.json`: Before a reminder mail: Ben is inside his quiet hours until 07:00 his time, Cara is not

<details><summary>Example: `call-host/api-quiet-of.json`</summary>

```json
{
  "request": {
    "v": 2,
    "users": [
      "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
      "1042"
    ]
  },
  "answer": {
    "v": 2,
    "quiet": [
      {
        "user": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
        "until": 1764482400000
      }
    ]
  }
}
```

</details>

#### Call `quiet`

`PUT /internal/call/v2/quiet`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `people` | list of object (1 to 100 items) | yes |
| `people[].user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `people[].enabled` | boolean | yes |
| `people[].start` | integer (0 to 1439) | yes |
| `people[].end` | integer (0 to 1439) | yes |
| `people[].timeZone` | string | yes |
| `dryRun` | boolean | no |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `dryRun` | boolean | yes |
| `added` | integer (0 or more) | yes |
| `updated` | integer (0 or more) | yes |
| `unchanged` | integer (0 or more) | yes |

Cases (2):

- `call-host/api-quiet-put-dry-run.json`: The hand-over's dry run: what it would do, nothing written
- `call-host/api-quiet-put.json`: The hand-over: the quiet hours a host kept, now kept by the service

<details><summary>Example: `call-host/api-quiet-put-dry-run.json`</summary>

```json
{
  "request": {
    "v": 2,
    "dryRun": true,
    "people": [
      {
        "user": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
        "enabled": true,
        "start": 1320,
        "end": 420,
        "timeZone": "Europe/Brussels"
      }
    ]
  },
  "answer": {
    "v": 2,
    "dryRun": true,
    "added": 0,
    "updated": 0,
    "unchanged": 1
  }
}
```

</details>

#### Call `devices/forget`

`POST /internal/call/v2/devices/forget`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `token` | string (1 to 4096 characters) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `forgotten` | boolean | yes |

Cases (1):

- `call-host/api-devices-forget.json`: A phone unpaired or moved to another account: its row forgotten

<details><summary>Example: `call-host/api-devices-forget.json`</summary>

```json
{
  "request": {
    "v": 2,
    "token": "fcm-token-ben-fixture"
  },
  "answer": {
    "v": 2,
    "forgotten": true
  }
}
```

</details>

#### Call `notices`

`POST /internal/call/v2/notices`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | no |
| `users` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (1 to 500 items) | no |
| `code` | string (matching `^[a-z0-9-]{1,40}$`) | yes |
| `call` | object | no |
| `call.with` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) | yes |
| `call.on` | boolean | yes |
| `call.text` | string (1 to 200 characters) | no |
| `data` | object | no |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `sent` | integer (0 or more) | yes |
| `shown` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 500 items) | no |

Cases (7):

- `call-host/api-notices-call-off.json`: The host turns the assistant's notice off
- `call-host/api-notices-call-text.json`: The host turns on a notice of its own in Ana's call with Ben, with its text in Ben's language
- `call-host/api-notices-host.json`: The host's own word to Ana's pages: a transcript of her call with Ben is ready
- `call-host/api-notices-many.json`: The host's own word to the pages of a team: the order's board changed
- `call-host/api-notices-too-many.json`: The tenant's host sent more notices this minute than the service takes: refused
- `call-host/api-notices-unlisted.json`: A notice whose code the call's policy does not list: sent to nobody
- `call-host/api-notices.json`: A standing notice to a person in a call: the other side turned its AI assistant on

<details><summary>Example: `call-host/api-notices-call-off.json`</summary>

```json
{
  "request": {
    "v": 2,
    "user": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "code": "assistant",
    "call": {
      "with": "emp_Ana-01",
      "on": false
    }
  },
  "answer": {
    "v": 2,
    "sent": 1
  }
}
```

</details>

#### Call `presence/set`

`POST /internal/call/v2/presence/set`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `mode` | `"available"`, `"busy"`, `"hidden"` | yes |
| `until` | integer (0 or more) or null | no |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `told` | integer (0 or more) | yes |

Cases (2):

- `call-host/api-presence-set-busy.json`: Ben chose Busy with no end: busy until the host sets another mode
- `call-host/api-presence-set.json`: Ana chose Busy until 16:30: her pages are told, her status worked out again

<details><summary>Example: `call-host/api-presence-set-busy.json`</summary>

```json
{
  "request": {
    "v": 2,
    "user": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "mode": "busy"
  },
  "answer": {
    "v": 2,
    "told": 1
  }
}
```

</details>

#### Call `presence/refresh`

`POST /internal/call/v2/presence/refresh`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `users` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (1 to 500 items) | yes |

Answer:

Only `v`.

Cases (1):

- `call-host/api-presence-refresh.json`: Ana and Ben are no longer matched: whom each may see is asked again

<details><summary>Example: `call-host/api-presence-refresh.json`</summary>

```json
{
  "request": {
    "v": 2,
    "users": [
      "emp_Ana-01",
      "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f"
    ]
  },
  "answer": {
    "v": 2
  }
}
```

</details>

#### Call `presence/shown`

`POST /internal/call/v2/presence/shown`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `users` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (1 to 500 items) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `shown` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 500 items) | yes |
| `connected` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 500 items) | yes |

Cases (1):

- `call-host/api-presence-shown.json`: Before a push "when away": who of Ana and Ben has a page on screen, and who has one connected

<details><summary>Example: `call-host/api-presence-shown.json`</summary>

```json
{
  "request": {
    "v": 2,
    "users": [
      "emp_Ana-01",
      "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f"
    ]
  },
  "answer": {
    "v": 2,
    "shown": [
      "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f"
    ],
    "connected": [
      "emp_Ana-01",
      "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f"
    ]
  }
}
```

</details>

#### Call `presence/online`

`GET /internal/call/v2/presence/online?<fields>`

Request:

Only `v`.

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `users` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 50000 items) | yes |
| `pages` | integer (0 or more) | yes |
| `pagesOf` | object | yes |

Cases (2):

- `call-host/api-presence-online-held.json`: One person's page is open in a session without calls: they are not online, and the page is not counted
- `call-host/api-presence-online.json`: The host's admin counts: everyone with a page connected now, and how many pages

<details><summary>Example: `call-host/api-presence-online-held.json`</summary>

```json
{
  "request": {
    "v": 2
  },
  "answer": {
    "v": 2,
    "users": [
      "emp_Ana-01"
    ],
    "pages": 1,
    "pagesOf": {
      "emp_Ana-01": 1
    }
  }
}
```

</details>

#### Call `settings`

`PUT /internal/call/v2/settings`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `nativeCalls` | `"off"`, `"testers"`, `"ios"`, `"android"`, `"on"` | yes |
| `videoCodec` | `"auto"`, `"h264"`, `"vp9"` | yes |
| `testers` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 100 items) | no |
| `lines` | object | no |
| `lines.keepHours` | integer (1 to 72) | no |
| `lines.perHour` | integer (0 to 200) | no |

Answer:

Only `v`.

Cases (2):

- `call-host/api-settings-testers.json`: An admin changed a switch: native calls for two testers, H.264 first, lines kept 12 hours
- `call-host/api-settings.json`: The host's switches, pushed on change and at each start

<details><summary>Example: `call-host/api-settings-testers.json`</summary>

```json
{
  "request": {
    "v": 2,
    "nativeCalls": "testers",
    "videoCodec": "h264",
    "testers": [
      "emp_Ana-01",
      "1042"
    ],
    "lines": {
      "keepHours": 12
    }
  },
  "answer": {
    "v": 2
  }
}
```

</details>

#### Call `settings/read`

`GET /internal/call/v2/settings?<fields>`

Request:

Only `v`.

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `nativeCalls` | `"off"`, `"testers"`, `"ios"`, `"android"`, `"on"` | yes |
| `videoCodec` | `"auto"`, `"h264"`, `"vp9"` | yes |
| `testers` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 100 items) | yes |
| `lines` | object | yes |
| `lines.keepHours` | integer (1 to 72) | yes |
| `lines.perHour` | integer (0 to 200) | yes |
| `kept` | `"registry"`, `"state"` | yes |

Cases (1):

- `call-host/api-settings-read.json`: The tenant's call settings as the service applies them: `GET settings`

<details><summary>Example: `call-host/api-settings-read.json`</summary>

```json
{
  "request": {
    "v": 2
  },
  "answer": {
    "v": 2,
    "nativeCalls": "testers",
    "videoCodec": "h264",
    "testers": [
      "emp_Ana-01",
      "1042"
    ],
    "lines": {
      "keepHours": 24,
      "perHour": 20
    },
    "kept": "registry"
  }
}
```

</details>

#### Call `calls/recent`

`GET /internal/call/v2/calls/recent?<fields>`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `limit` | integer (1 to 50) | no |
| `before` | integer (0 or more) | no |
| `with` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | no |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `calls` | list of object (at most 50 items) | yes |
| `calls[].callId` | string (1 to 100 characters) | yes |
| `calls[].kind` | `"pair"`, `"meeting"`, `"room"` | yes |
| `calls[].with` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 7 items) | yes |
| `calls[].media` | `"audio"`, `"video"` or null | yes |
| `calls[].direction` | `"out"`, `"in"` | yes |
| `calls[].outcome` | `"answered"`, `"unanswered"`, `"refused"`, `"busy"`, `"failed"` | yes |
| `calls[].at` | integer (0 or more) | yes |
| `calls[].answeredAt` | integer (0 or more) | no |
| `calls[].durationS` | integer (0 or more) | no |
| `calls[].lines` | integer (0 or more) | no |

Cases (3):

- `call-host/api-calls-recent-lines.json`: Cara's last call, whose lines the service keeps
- `call-host/api-calls-recent-with.json`: The page after it, with Ben alone: none
- `call-host/api-calls-recent.json`: Ana's recent calls, newest first: a meeting she was rung to, a call she answered, one she placed that nobody answered, one she placed while Cara was in another call

<details><summary>Example: `call-host/api-calls-recent-lines.json`</summary>

```json
{
  "request": {
    "v": 2,
    "user": "1042",
    "limit": "1"
  },
  "answer": {
    "v": 2,
    "calls": [
      {
        "callId": "call-fixture-7",
        "kind": "pair",
        "with": [
          "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f"
        ],
        "media": "audio",
        "direction": "in",
        "outcome": "answered",
        "at": 1764460800000,
        "answeredAt": 1764460804000,
        "durationS": 296,
        "lines": 3
      }
    ]
  }
}
```

</details>

#### Call `calls/transcript`

`GET /internal/call/v2/calls/transcript?<fields>`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `callId` | string (1 to 100 characters) | yes |
| `after` | integer (0 to 2000) | no |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `callId` | string (1 to 100 characters) | yes |
| `people` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) (2 items) | yes |
| `startedAt` | integer (0 or more) | yes |
| `answeredAt` | integer (0 or more) or null | yes |
| `endedAt` | integer (0 or more) or null | yes |
| `context` | object or null | yes |
| `lines` | list of object (at most 500 items) | yes |
| `lines[].n` | integer (1 to 2000) | yes |
| `lines[].from` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) | yes |
| `lines[].text` | string (1 to 500 characters) | yes |
| `lines[].at` | integer (0 or more) | yes |
| `more` | boolean | yes |

Cases (2):

- `call-host/api-calls-transcript-after.json`: The same call while it runs, after the line the host read last
- `call-host/api-calls-transcript.json`: The lines the service kept of Ben's call to Cara, after it ended

<details><summary>Example: `call-host/api-calls-transcript-after.json`</summary>

```json
{
  "request": {
    "v": 2,
    "callId": "call-fixture-7",
    "after": "2"
  },
  "answer": {
    "v": 2,
    "callId": "call-fixture-7",
    "people": [
      "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
      "1042"
    ],
    "startedAt": 1764460800000,
    "answeredAt": 1764460804000,
    "endedAt": null,
    "context": {
      "order": "A-1047"
    },
    "lines": [
      {
        "n": 3,
        "from": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
        "text": "Prima, dank je.",
        "at": 1764460812000
      }
    ],
    "more": false
  }
}
```

</details>

#### Call `calls/transcript/remove`

`POST /internal/call/v2/calls/transcript/remove`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `callId` | string (1 to 100 characters) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `removed` | boolean | yes |

Cases (1):

- `call-host/api-calls-transcript-remove.json`: The host removes a call's kept lines before their hours are up

<details><summary>Example: `call-host/api-calls-transcript-remove.json`</summary>

```json
{
  "request": {
    "v": 2,
    "callId": "call-fixture-7"
  },
  "answer": {
    "v": 2,
    "removed": true
  }
}
```

</details>

#### Call `phones`

`PUT /internal/call/v2/phones`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `phones` | list of object (1 to 100 items) | yes |
| `phones[].id` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | no |
| `phones[].user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `phones[].token` | string (32 to 4096 characters, matching `^[A-Za-z0-9_:-]+$`) | yes |
| `phones[].platform` | `"ios"`, `"android"` | yes |
| `phones[].app` | string (3 to 200 characters) or null | no |
| `phones[].voipToken` | string (matching `^[0-9a-fA-F]{64,200}$`) or null | no |
| `phones[].callKey` | string (at most 200 characters) or null | no |
| `phones[].calls` | integer (0 to 1000) or null | no |
| `phones[].missing` | list of `"notifications"`, `"channel"`, `"fullScreen"`, `"microphone"`, `"telecom"`, `"voip"`, `"camera"`, `"bluetooth"`, `"battery"` (at most 18 items) or null | no |
| `phones[].endpoint` | string (1 to 2000 characters) or null | no |
| `phones[].session` | string (1 to 200 characters) or null | no |
| `phones[].lookup` | string (matching `^[0-9a-f]{64}$`) or null | no |
| `phones[].seenAt` | integer (0 or more) | no |
| `dryRun` | boolean | no |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `dryRun` | boolean | yes |
| `added` | integer (0 or more) | yes |
| `updated` | integer (0 or more) | yes |
| `unchanged` | integer (0 or more) | yes |
| `moved` | integer (0 or more) | yes |

Cases (3):

- `call-host/api-phones-put-dry-run.json`: The hand-over's dry run: what it would do, nothing written
- `call-host/api-phones-put-forwarded.json`: An older store build paired at the host's own route: the host forwards the pairing it checked
- `call-host/api-phones-put.json`: The host hands its phones over to the service: Ben's iPhone and Ana's Android phone, as its rows keep them

<details><summary>Example: `call-host/api-phones-put-dry-run.json`</summary>

```json
{
  "request": {
    "v": 2,
    "phones": [
      {
        "id": "phone-0042",
        "user": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
        "token": "fcm-token-ben-fixture:APA91bH-0123456789abcdefghijklmnopqrstuvwxyz",
        "platform": "ios",
        "app": "com.example.acme",
        "voipToken": "a3f1a3f1a3f1a3f1a3f1a3f1a3f1a3f1a3f1a3f1a3f1a3f1a3f1a3f1a3f1a3f1",
        "callKey": "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAElgtqFk5bC2YXpYPhioGZuuLJMu+dgj+eK00xaWxb6t6JrUAhm7joFMb4U+mWtId5IDHIKuExBgjdYbUcRs383g==",
        "calls": 2,
        "missing": null,
        "endpoint": null,
        "session": "session-ben-fixture",
        "lookup": "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc",
        "seenAt": 1764460000000
      },
      {
        "id": "phone-0043",
        "user": "emp_Ana-01",
        "token": "fcm-token-ana-fixture:APA91bH-0123456789abcdefghijklmnopqrstuvwxyz",
        "platform": "android",
        "app": "com.example.acme",
        "voipToken": null,
        "callKey": "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAElgtqFk5bC2YXpYPhioGZuuLJMu+dgj+eK00xaWxb6t6JrUAhm7joFMb4U+mWtId5IDHIKuExBgjdYbUcRs383g==",
        "calls": 2,
        "missing": [
          "camera"
        ],
        "endpoint": "https://push.example/ana-fixture-chrome",
        "session": "session-ana-fixture",
        "seenAt": 1764460500000
      }
    ],
    "dryRun": true
  },
  "answer": {
    "v": 2,
    "dryRun": true,
    "added": 2,
    "updated": 0,
    "unchanged": 0,
    "moved": 0
  }
}
```

</details>

#### Call `phones/list`

`GET /internal/call/v2/phones?<fields>`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `phones` | list of object (at most 5 items) | yes |
| `phones[].id` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `phones[].dev` | string (1 to 100 characters) | yes |
| `phones[].platform` | `"ios"`, `"android"` | yes |
| `phones[].app` | string (at most 200 characters) or null | yes |
| `phones[].calls` | integer (0 or more) | yes |
| `phones[].native` | boolean | yes |
| `phones[].missing` | list of `"notifications"`, `"channel"`, `"fullScreen"`, `"microphone"`, `"telecom"`, `"voip"`, `"camera"`, `"bluetooth"`, `"battery"` (at most 18 items) or null | yes |
| `phones[].registeredAt` | integer (0 or more) | yes |
| `phones[].seenAt` | integer (0 or more) | yes |

Cases (1):

- `call-host/api-phones-list.json`: Ben's phones for the host's "your devices" page: `GET phones?user`

<details><summary>Example: `call-host/api-phones-list.json`</summary>

```json
{
  "request": {
    "v": 2,
    "user": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f"
  },
  "answer": {
    "v": 2,
    "phones": [
      {
        "id": "phone-0042",
        "dev": "q8vD2kXc0bTj3mWn",
        "platform": "ios",
        "app": "com.example.acme",
        "calls": 2,
        "native": true,
        "missing": null,
        "registeredAt": 1764460000000,
        "seenAt": 1764466200000
      }
    ]
  }
}
```

</details>

#### Call `ice`

`POST /internal/call/v2/ice`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `iceServers` | list of object (at most 20 items) | yes |
| `iceServers[].urls` | string or list of string | yes |

Cases (1):

- `call-host/api-ice.json`: The relay servers of a connection that is not a call (a host's own use of the media path): no Cloudflare

<details><summary>Example: `call-host/api-ice.json`</summary>

```json
{
  "request": {
    "v": 2,
    "user": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f"
  },
  "answer": {
    "v": 2,
    "iceServers": [
      {
        "urls": [
          "stun:stun.example.org:3478"
        ]
      }
    ]
  }
}
```

</details>

#### Call `users/export`

`GET /internal/call/v2/users/<user>/export`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `records` | list of object | yes |
| `events` | list of object | yes |
| `links` | list of object | yes |
| `rooms` | list of object | no |
| `presence` | object or null | no |
| `presence.mode` | `"available"`, `"busy"`, `"hidden"` | yes |
| `presence.until` | integer (0 or more) or null | yes |
| `lines` | list of object | no |
| `lines[].callId` | string (1 to 100 characters) | yes |
| `lines[].with` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) | yes |
| `lines[].startedAt` | integer (0 or more) | yes |
| `lines[].endedAt` | integer (0 or more) or null | yes |
| `lines[].lines` | list of object (at most 2000 items) | yes |
| `lines[].lines[].text` | string (1 to 500 characters) | yes |
| `lines[].lines[].at` | integer (0 or more) | yes |
| `phones` | list of object (at most 5 items) | no |
| `phones[].platform` | `"ios"`, `"android"` | yes |
| `phones[].app` | string (at most 200 characters) or null | yes |
| `phones[].calls` | integer (0 or more) | yes |
| `phones[].missing` | list of `"notifications"`, `"channel"`, `"fullScreen"`, `"microphone"`, `"telecom"`, `"voip"`, `"camera"`, `"bluetooth"`, `"battery"` (at most 18 items) or null | yes |
| `phones[].registeredAt` | integer (0 or more) | yes |
| `phones[].seenAt` | integer (0 or more) | yes |
| `quiet` | object or null | no |
| `quiet.enabled` | boolean | yes |
| `quiet.start` | integer (0 to 1439) | yes |
| `quiet.end` | integer (0 to 1439) | yes |
| `quiet.timeZone` | string | yes |
| `held` | list of object (at most 200 items) | no |
| `held[].title` | string (1 to 120 characters) | yes |
| `held[].url` | string (at most 1000 characters) or null | yes |
| `held[].at` | integer (0 or more) | yes |
| `held[].releaseAt` | integer (0 or more) | yes |

Cases (6):

- `call-host/api-users-export-lines.json`: Cara's data while the service keeps the lines of a call she was in: the lines she said
- `call-host/api-users-export-phones.json`: My data at a tenant whose record has the service keep its phones: Ben's iPhone is in it
- `call-host/api-users-export-quiet.json`: My data at a tenant whose record turns quiet hours on, at night: my window and what waits for its end
- `call-host/api-users-export-rooms.json`: Ben's data, with his part of the rooms
- `call-host/api-users-export-service-choice.json`: My data at a tenant whose record has the service keep the presence choice: the choice is in it
- `call-host/api-users-export.json`: My data: the person's call records, events and links

<details><summary>Example: `call-host/api-users-export-lines.json`</summary>

```json
{
  "request": {
    "v": 2,
    "user": "1042"
  },
  "answer": {
    "v": 2,
    "user": "1042",
    "records": [],
    "events": [],
    "links": [],
    "rooms": [],
    "lines": [
      {
        "callId": "call-fixture-7",
        "with": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
        "startedAt": 1764460800000,
        "endedAt": 1764461100000,
        "lines": [
          {
            "text": "Oui, elle part demain.",
            "at": 1764460809000
          }
        ]
      }
    ]
  }
}
```

</details>

#### Call `users/delete`

`DELETE /internal/call/v2/users/<user>`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `deleted` | object | yes |
| `deleted.records` | integer (0 or more) | yes |
| `deleted.events` | integer (0 or more) | yes |
| `deleted.links` | integer (0 or more) | yes |
| `deleted.rooms` | integer (0 or more) | no |
| `deleted.places` | integer (0 or more) | no |
| `deleted.presence` | integer (0 or more) | no |
| `deleted.lines` | integer (0 or more) | no |
| `deleted.phones` | integer (0 or more) | no |
| `deleted.quiet` | integer (0 or more) | no |
| `deleted.held` | integer (0 or more) | no |

Cases (6):

- `call-host/api-users-delete-lines.json`: Cara's account goes: the kept lines of the calls she was in go with it
- `call-host/api-users-delete-phones.json`: Ben's account deleted at a tenant whose record has the service keep its phones: his phones go too
- `call-host/api-users-delete-quiet.json`: Ben's account deleted at a tenant whose record turns quiet hours on: his window and what was held go
- `call-host/api-users-delete-rooms.json`: Ana's account goes: her rooms are deleted, her rows in others' are a former participant's
- `call-host/api-users-delete-service-choice.json`: An account's deletion at a tenant whose record has the service keep the presence choice: the choice goes too
- `call-host/api-users-delete.json`: An account's deletion: the person's call data deleted, with counts

<details><summary>Example: `call-host/api-users-delete-lines.json`</summary>

```json
{
  "request": {
    "v": 2,
    "user": "1042"
  },
  "answer": {
    "v": 2,
    "deleted": {
      "records": 0,
      "events": 0,
      "links": 0,
      "rooms": 0,
      "places": 0,
      "lines": 1
    }
  }
}
```

</details>

#### Call `admin/turn`

`GET /internal/call/v2/admin/turn?<fields>`

Request:

Only `v`.

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `configured` | boolean | yes |

Cases (1):

- `call-host/api-admin-turn.json`: The admin's TURN page

<details><summary>Example: `call-host/api-admin-turn.json`</summary>

```json
{
  "request": {
    "v": 2
  },
  "answer": {
    "v": 2,
    "configured": true,
    "estimateBytes": 1048576,
    "stopBytes": 1073741824,
    "stoppedAt": null
  }
}
```

</details>

#### Call `admin/calls`

`GET /internal/call/v2/admin/calls?<fields>`

Request:

Only `v`.

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `calls` | list of object | yes |
| `calls[].callId` | string (1 to 100 characters) | yes |
| `calls[].people` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) | yes |
| `calls[].since` | any | yes |

Cases (2):

- `call-host/api-admin-calls.json`: The admin's list of calls running now
- `call-host/api-refused-suspended.json`: A suspended tenant's host asks its live calls: refused, the tenant is suspended

<details><summary>Example: `call-host/api-admin-calls.json`</summary>

```json
{
  "request": {
    "v": 2
  },
  "answer": {
    "v": 2,
    "calls": [
      {
        "callId": "call-fixture-1",
        "people": [
          "emp_Ana-01",
          "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f"
        ],
        "since": 1764460805000
      }
    ]
  }
}
```

</details>

#### Call `status`

`GET /internal/call/v2/status?<fields>`

Request:

Only `v`.

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `ok` | boolean | yes |
| `mode` | `"embedded"`, `"standalone"` | yes |
| `turn` | `"up"`, `"down"`, `"unknown"` | no |
| `tenant` | object | no |
| `tenant.status` | `"pending"`, `"active"`, `"suspended"` | yes |

Cases (4):

- `call-host/api-status-suspended.json`: A suspended tenant still asks the service's status, and reads that it is suspended
- `call-host/api-status-tenant.json`: The service's light, and the asking tenant's own status: active
- `call-host/api-status-turn.json`: The service's light with its TURN part
- `call-host/api-status.json`: The service's light, and the host's own health check of the service

<details><summary>Example: `call-host/api-status-suspended.json`</summary>

```json
{
  "request": {
    "v": 2
  },
  "answer": {
    "v": 2,
    "ok": true,
    "mode": "standalone",
    "turn": "up",
    "tenant": {
      "status": "suspended"
    }
  }
}
```

</details>

#### Call `meetings/people`

`GET /internal/call/v2/meetings/people?<fields>`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `callId` | string (1 to 100 characters) | yes |
| `user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `people` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 4 items) | yes |

Cases (1):

- `call-host/api-meetings-people.json`: The host's picker leaves out who is in the meeting (joined or rung) Ana is in

<details><summary>Example: `call-host/api-meetings-people.json`</summary>

```json
{
  "request": {
    "v": 2,
    "callId": "mtg_f50-2",
    "user": "emp_Ana-01"
  },
  "answer": {
    "v": 2,
    "people": [
      "emp_Ana-01",
      "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
      "1042"
    ]
  }
}
```

</details>

#### Call `rooms/close`

`POST /internal/call/v2/rooms/close`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `room` | string (matching `^[A-Za-z0-9_-]{22}$`) | yes |
| `reason` | string (1 to 50 characters) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `closed` | boolean | yes |

Cases (1):

- `call-host/api-rooms-close.json`: Ana's account goes: her live meeting ends for everyone and is closed

<details><summary>Example: `call-host/api-rooms-close.json`</summary>

```json
{
  "request": {
    "v": 2,
    "room": "room0000000000000000r1",
    "reason": "account-deleted"
  },
  "answer": {
    "v": 2,
    "closed": true
  }
}
```

</details>

#### Call `rooms/guests`

`POST /internal/call/v2/rooms/guests`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `room` | string (matching `^[A-Za-z0-9_-]{22}$`) | yes |
| `invitedBy` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `id` | guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) | yes |
| `token` | string (32 to 100 characters) | yes |
| `expiresAt` | integer (0 or more) | yes |

Cases (1):

- `call-host/api-rooms-guests.json`: Ana invites a guest by address: the host mails the link with this token

<details><summary>Example: `call-host/api-rooms-guests.json`</summary>

```json
{
  "request": {
    "v": 2,
    "room": "room0000000000000000r1",
    "invitedBy": "emp_Ana-01"
  },
  "answer": {
    "v": 2,
    "id": "guest_Gus_e05-",
    "token": "guest-invitation-token-for-the-fixtures-only-aaaaaaaa",
    "expiresAt": 1764471600000
  }
}
```

</details>

#### Call `rooms/guests/list`

`GET /internal/call/v2/rooms/guests/list?<fields>`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `room` | string (matching `^[A-Za-z0-9_-]{22}$`) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `guests` | list of object (at most 200 items) | yes |
| `guests[].id` | guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) | yes |
| `guests[].state` | `"invited"`, `"lobby"`, `"admitted"`, `"denied"`, `"removed"`, `"left"` | yes |
| `guests[].name` | string (at most 60 characters) or null | yes |

Cases (1):

- `call-host/api-rooms-guests-list.json`: Where the meeting's guests are

<details><summary>Example: `call-host/api-rooms-guests-list.json`</summary>

```json
{
  "request": {
    "v": 2,
    "room": "room0000000000000000r1"
  },
  "answer": {
    "v": 2,
    "guests": [
      {
        "id": "guest_Gus_e05-",
        "state": "admitted",
        "name": "Eve"
      }
    ]
  }
}
```

</details>

#### Call `rooms/guests/revoke`

`POST /internal/call/v2/rooms/guests/revoke`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `room` | string (matching `^[A-Za-z0-9_-]{22}$`) | yes |
| `id` | guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `revoked` | boolean | yes |

Cases (1):

- `call-host/api-rooms-guests-revoke.json`: Ana takes a guest's invitation back

<details><summary>Example: `call-host/api-rooms-guests-revoke.json`</summary>

```json
{
  "request": {
    "v": 2,
    "room": "room0000000000000000r1",
    "id": "guest_Gus_e05-"
  },
  "answer": {
    "v": 2,
    "revoked": true
  }
}
```

</details>

#### Call `rooms/transcript`

`GET /internal/call/v2/rooms/transcript?<fields>`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `room` | string (matching `^[A-Za-z0-9_-]{22}$`) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `lang` | string (2 to 35 characters) | yes |
| `title` | string (at most 200 characters) | yes |
| `lines` | list of object (at most 5000 items) | yes |
| `lines[].person` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) | yes |
| `lines[].name` | string (at most 200 characters) | yes |
| `lines[].text` | string (1 to 2000 characters) | yes |
| `lines[].at` | integer (0 or more) | yes |

Cases (1):

- `call-host/api-rooms-transcript.json`: The kept lines of the meeting, for its recap

<details><summary>Example: `call-host/api-rooms-transcript.json`</summary>

```json
{
  "request": {
    "v": 2,
    "room": "room0000000000000000r1"
  },
  "answer": {
    "v": 2,
    "lang": "en",
    "title": "Weekly review",
    "lines": [
      {
        "person": "emp_Ana-01",
        "name": "Ana",
        "text": "Welcome, everyone.",
        "at": 1764460800000
      },
      {
        "person": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
        "name": "Ben",
        "text": "Thanks, the numbers are in.",
        "at": 1764460804000
      }
    ]
  }
}
```

</details>

#### Call `rooms/recap`

`PUT /internal/call/v2/rooms/recap`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `room` | string (matching `^[A-Za-z0-9_-]{22}$`) | yes |
| `status` | `"ready"`, `"failed"`, `"queued"` | yes |
| `summary` | string (at most 4000 characters) | no |
| `keyPoints` | list of string (1 to 500 characters) (at most 20 items) | no |
| `actionItems` | list of string (1 to 500 characters) (at most 20 items) | no |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `kept` | boolean | yes |

Cases (2):

- `call-host/api-rooms-recap-queued.json`: The host's AI is away: the recap is queued, and written when it is back
- `call-host/api-rooms-recap.json`: The host's model wrote the recap

<details><summary>Example: `call-host/api-rooms-recap-queued.json`</summary>

```json
{
  "request": {
    "v": 2,
    "room": "room0000000000000000r1",
    "status": "queued"
  },
  "answer": {
    "v": 2,
    "kept": true
  }
}
```

</details>

#### Call `usage`

`GET /internal/call/v2/usage?<fields>`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `month` | string (matching `^\d{4}-(0[1-9]\|1[0-2])$`) | no |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `month` | string (matching `^\d{4}-(0[1-9]\|1[0-2])$`) | yes |
| `counts` | object | yes |
| `counts.messages` | integer (0 or more) | no |
| `counts.conversations` | integer (0 or more) | no |
| `counts.calls` | integer (0 or more) | no |
| `counts.callMinutes` | integer (0 or more) | no |
| `counts.rooms` | integer (0 or more) | no |
| `counts.roomMinutes` | integer (0 or more) | no |
| `counts.pushSends` | integer (0 or more) | no |
| `counts.notices` | integer (0 or more) | no |
| `counts.storageBytes` | integer (0 or more) | no |
| `counts.turnBytes` | integer (0 or more) | no |
| `counts.sfuBytes` | integer (0 or more) | no |
| `counts.turnMeasuredBytes` | integer (0 or more) | no |
| `days` | list of object (at most 31 items) | yes |
| `days[].day` | string (matching `^\d{4}-\d{2}-\d{2}$`) | yes |
| `days[].counts` | object | yes |
| `days[].counts.messages` | integer (0 or more) | no |
| `days[].counts.conversations` | integer (0 or more) | no |
| `days[].counts.calls` | integer (0 or more) | no |
| `days[].counts.callMinutes` | integer (0 or more) | no |
| `days[].counts.rooms` | integer (0 or more) | no |
| `days[].counts.roomMinutes` | integer (0 or more) | no |
| `days[].counts.pushSends` | integer (0 or more) | no |
| `days[].counts.notices` | integer (0 or more) | no |
| `days[].counts.storageBytes` | integer (0 or more) | no |
| `days[].counts.turnBytes` | integer (0 or more) | no |
| `days[].counts.sfuBytes` | integer (0 or more) | no |
| `days[].counts.turnMeasuredBytes` | integer (0 or more) | no |
| `limits` | object | yes |
| `limits.messages` | integer (0 or more) | no |
| `limits.conversations` | integer (0 or more) | no |
| `limits.calls` | integer (0 or more) | no |
| `limits.callMinutes` | integer (0 or more) | no |
| `limits.rooms` | integer (0 or more) | no |
| `limits.roomMinutes` | integer (0 or more) | no |
| `limits.pushSends` | integer (0 or more) | no |
| `limits.notices` | integer (0 or more) | no |
| `limits.storageBytes` | integer (0 or more) | no |
| `limits.turnBytes` | integer (0 or more) | no |
| `limits.sfuBytes` | integer (0 or more) | no |
| `limits.turnMeasuredBytes` | integer (0 or more) | no |
| `warnAt` | number (0 to 1) | yes |

Cases (2):

- `call-host/api-usage-none.json`: A tenant with nothing counted yet this month and no limits
- `call-host/api-usage.json`: The admin's usage page: the month so far, by day, and the tenant's limits

<details><summary>Example: `call-host/api-usage-none.json`</summary>

```json
{
  "request": {
    "v": 2
  },
  "answer": {
    "v": 2,
    "month": "2026-12",
    "counts": {},
    "days": [],
    "limits": {},
    "warnAt": 0.8
  }
}
```

</details>

### Events

| Name | Type | Since |
| :--- | :--- | :--- |
| [`ring.started`](#event-ringstarted) | event | 2.0 |
| [`ring.ended`](#event-ringended) | event | 2.0 |
| [`call.missed`](#event-callmissed) | event | 2.0 |
| [`call.answered`](#event-callanswered) | event | 2.0 |
| [`call.ended`](#event-callended) | event | 2.0 |
| [`call.event`](#event-callevent) | event | 2.0 |
| [`call.state`](#event-callstate) | event | 2.0 |
| [`caption.line`](#event-captionline) | event | 2.0 |
| [`meeting.started`](#event-meetingstarted) | event | 2.0 |
| [`meeting.joined`](#event-meetingjoined) | event | 2.0 |
| [`meeting.left`](#event-meetingleft) | event | 2.0 |
| [`meeting.ended`](#event-meetingended) | event | 2.0 |
| [`meeting.added`](#event-meetingadded) | event | 2.0 |
| [`budget.level`](#event-budgetlevel) | event | 2.0 |
| [`usage.level`](#event-usagelevel) | event | 2.0 |
| [`room.scheduled`](#event-roomscheduled) | event | 2.0 |
| [`room.changed`](#event-roomchanged) | event | 2.0 |
| [`room.cancelled`](#event-roomcancelled) | event | 2.0 |
| [`room.deleted`](#event-roomdeleted) | event | 2.0 |
| [`room.reminder`](#event-roomreminder) | event | 2.0 |
| [`room.started`](#event-roomstarted) | event | 2.0 |
| [`room.joined`](#event-roomjoined) | event | 2.0 |
| [`room.left`](#event-roomleft) | event | 2.0 |
| [`room.ended`](#event-roomended) | event | 2.0 |
| [`recap.wanted`](#event-recapwanted) | event | 2.0 |
| [`quiet.released`](#event-quietreleased) | event | 2.5 |
| [`tenant.status`](#event-tenantstatus) | event | 2.0 |

#### Event `ring.started`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `callId` | string (1 to 100 characters) | yes |
| `from` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) | yes |
| `to` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `media` | `"audio"`, `"video"` | yes |
| `context` | object or null | yes |
| `groupId` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null | no |
| `link` | boolean | no |
| `until` | integer (0 or more) | yes |
| `ticket` | string (1 to 2000 characters) | yes |
| `onScreen` | boolean | yes |
| `rungEndpoints` | list of string (at most 2000 characters) (at most 20 items) | yes |
| `name` | string (1 to 60 characters) | no |

Cases (3):

- `call-host/event-ring-started-context.json`: Ben's ring, with the context the host answered (not the one the page sent)
- `call-host/event-ring-started-guest.json`: A guest rings a link's owner: the push says the name the guest typed
- `call-host/event-ring-started.json`: A ring began: the host sends the ring's web push to away browsers, skipping the phones' own Chrome

<details><summary>Example: `call-host/event-ring-started-context.json`</summary>

```json
{
  "v": 2,
  "id": "1764460900000-0",
  "tenant": "acme",
  "type": "ring.started",
  "at": 1764460900000,
  "data": {
    "callId": "c-ctx-1",
    "from": "emp_Ana-01",
    "to": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "media": "audio",
    "context": {
      "order": "A-1042"
    },
    "until": 1764460960000,
    "ticket": "ticket-fixture-ctx",
    "onScreen": false,
    "rungEndpoints": []
  }
}
```

</details>

#### Event `ring.ended`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `callId` | string (1 to 100 characters) | yes |
| `to` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `answered` | boolean | yes |

Cases (1):

- `call-host/event-ring-ended.json`: A ring is over: the ring's web push is replaced

<details><summary>Example: `call-host/event-ring-ended.json`</summary>

```json
{
  "v": 2,
  "id": "1764460805000-0",
  "tenant": "acme",
  "type": "ring.ended",
  "at": 1764460800000,
  "data": {
    "callId": "call-fixture-1",
    "to": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "answered": true
  }
}
```

</details>

#### Event `call.missed`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `callId` | string (1 to 100 characters) | yes |
| `from` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) | yes |
| `to` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `context` | object or null | yes |
| `groupId` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null | no |
| `link` | boolean | no |
| `rungEndpoints` | list of string (at most 2000 characters) (at most 20 items) | no |
| `line` | object | no |
| `line.conv` | id (1 to 64 of `A-Z a-z 0-9 _ -`) | yes |
| `line.key` | string (1 to 200 characters) | yes |
| `line.id` | id (1 to 64 of `A-Z a-z 0-9 _ -`) | yes |
| `line.seq` | integer (1 or more) | yes |

Cases (4):

- `call-host/event-call-missed-context.json`: Ben missed the call: the host is told it with the call's context
- `call-host/event-call-missed-line.json`: A missed call whose line the service wrote itself in the conversation `authorize` named
- `call-host/event-call-missed-told.json`: A missed call the service told Ben's phone itself: the host's push skips that phone
- `call-host/event-call-missed.json`: A missed call: the host writes "Missed call from X" once (by call id) and pushes it

<details><summary>Example: `call-host/event-call-missed-context.json`</summary>

```json
{
  "v": 2,
  "id": "1764460900000-0",
  "tenant": "acme",
  "type": "call.missed",
  "at": 1764460900000,
  "data": {
    "callId": "c-ctx-1",
    "from": "emp_Ana-01",
    "to": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "context": {
      "order": "A-1042"
    },
    "rungEndpoints": []
  }
}
```

</details>

#### Event `call.answered`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `callId` | string (1 to 100 characters) | yes |
| `from` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) | yes |
| `to` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) | yes |
| `media` | `"audio"`, `"video"` | yes |
| `at` | integer (0 or more) | yes |

Cases (1):

- `call-host/event-call-answered.json`: An answered call: the host's recent calls; the lines start being kept where the policy said keep

<details><summary>Example: `call-host/event-call-answered.json`</summary>

```json
{
  "v": 2,
  "id": "1764460805000-1",
  "tenant": "acme",
  "type": "call.answered",
  "at": 1764460800000,
  "data": {
    "callId": "call-fixture-1",
    "from": "emp_Ana-01",
    "to": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "media": "video",
    "at": 1764460805000
  }
}
```

</details>

#### Event `call.ended`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `callId` | string (1 to 100 characters) | yes |
| `people` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) (1 to 4 items) | yes |
| `reason` | string (1 to 50 characters) | yes |
| `startedAt` | integer (0 or more) | yes |
| `answeredAt` | integer (0 or more) or null | yes |
| `endedAt` | integer (0 or more) | yes |
| `relayed` | any | yes |
| `context` | object or null | yes |
| `groupId` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null | no |
| `link` | boolean | no |
| `lines` | integer (0 or more) | no |

Cases (2):

- `call-host/event-call-ended-lines.json`: A call whose lines the service keeps ended: how many it keeps
- `call-host/event-call-ended.json`: A call ended: the kept lines end, the summary is written, the transcript offered

<details><summary>Example: `call-host/event-call-ended-lines.json`</summary>

```json
{
  "v": 2,
  "id": "1764461100000-0",
  "tenant": "acme",
  "type": "call.ended",
  "at": 1764461100000,
  "data": {
    "callId": "call-fixture-7",
    "people": [
      "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
      "1042"
    ],
    "reason": "hang-up",
    "startedAt": 1764460800000,
    "answeredAt": 1764460804000,
    "endedAt": 1764461100000,
    "relayed": false,
    "context": {
      "order": "A-1047"
    },
    "lines": 3
  }
}
```

</details>

#### Event `call.event`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `kind` | `"rung"`, `"refused"`, `"busy"`, `"answered"`, `"unanswered"`, `"failed"`, `"ended"` | yes |
| `callId` | string (1 to 100 characters) | yes |
| `from` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) | yes |
| `to` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) | yes |
| `at` | integer (0 or more) | yes |

Cases (1):

- `call-host/event-call-event.json`: One step of a call, for the host's own log

<details><summary>Example: `call-host/event-call-event.json`</summary>

```json
{
  "v": 2,
  "id": "1764460805000-2",
  "tenant": "acme",
  "type": "call.event",
  "at": 1764460800000,
  "data": {
    "kind": "answered",
    "callId": "call-fixture-1",
    "from": "emp_Ana-01",
    "to": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "at": 1764460805000
  }
}
```

</details>

#### Event `call.state`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `inCall` | boolean | yes |
| `meeting` | boolean | no |

Cases (1):

- `call-host/event-call-state.json`: "In a call" in a person's status: on every change and once a minute while a call runs (the host's flag lapses after 150 s)

<details><summary>Example: `call-host/event-call-state.json`</summary>

```json
{
  "v": 2,
  "id": "1764460805000-3",
  "tenant": "acme",
  "type": "call.state",
  "at": 1764460800000,
  "data": {
    "user": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "inCall": true
  }
}
```

</details>

#### Event `caption.line`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `callId` | string (1 to 100 characters) | yes |
| `from` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) | yes |
| `to` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) | yes |
| `text` | string (1 to 2000 characters) | yes |
| `at` | integer (0 or more) | yes |

Cases (1):

- `call-host/event-caption-line.json`: A caption line of a call whose policy said keep: kept for the host's transcript and summary; its speaker is its `from`

<details><summary>Example: `call-host/event-caption-line.json`</summary>

```json
{
  "v": 2,
  "id": "1764460807000-0",
  "tenant": "acme",
  "type": "caption.line",
  "at": 1764460800000,
  "data": {
    "callId": "call-fixture-1",
    "from": "emp_Ana-01",
    "to": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "text": "Guten Tag, können Sie mich hören?",
    "at": 1764460807000
  }
}
```

</details>

#### Event `meeting.started`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `callId` | string (1 to 100 characters) | yes |
| `people` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) (1 to 4 items) | yes |
| `context` | object or null | yes |
| `groupId` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null | no |
| `link` | boolean | no |

Cases (1):

- `call-host/event-meeting-started.json`: A call grew into a small meeting (or a group started one): the group's line, the push to those added

<details><summary>Example: `call-host/event-meeting-started.json`</summary>

```json
{
  "v": 2,
  "id": "1764460900000-0",
  "tenant": "acme",
  "type": "meeting.started",
  "at": 1764460800000,
  "data": {
    "callId": "mtg_f50-2",
    "people": [
      "emp_Ana-01",
      "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
      "1042"
    ],
    "context": null
  }
}
```

</details>

#### Event `meeting.joined`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `callId` | string (1 to 100 characters) | yes |
| `people` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) (1 to 4 items) | yes |
| `context` | object or null | yes |
| `groupId` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null | no |
| `link` | boolean | no |

Cases (1):

- `call-host/event-meeting-joined.json`: Someone joined a small meeting

<details><summary>Example: `call-host/event-meeting-joined.json`</summary>

```json
{
  "v": 2,
  "id": "1764460905000-0",
  "tenant": "acme",
  "type": "meeting.joined",
  "at": 1764460800000,
  "data": {
    "callId": "mtg_f50-2",
    "people": [
      "1042"
    ],
    "context": null
  }
}
```

</details>

#### Event `meeting.left`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `callId` | string (1 to 100 characters) | yes |
| `people` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) (0 to 4 items) | yes |
| `context` | object or null | yes |
| `groupId` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null | no |
| `link` | boolean | no |

Cases (1):

- `call-host/event-meeting-left.json`: Someone left a small meeting

<details><summary>Example: `call-host/event-meeting-left.json`</summary>

```json
{
  "v": 2,
  "id": "1764461000000-0",
  "tenant": "acme",
  "type": "meeting.left",
  "at": 1764460800000,
  "data": {
    "callId": "mtg_f50-2",
    "people": [
      "1042"
    ],
    "context": null
  }
}
```

</details>

#### Event `meeting.ended`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `callId` | string (1 to 100 characters) | yes |
| `people` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) (0 to 4 items) | yes |
| `context` | object or null | yes |
| `groupId` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null | no |
| `link` | boolean | no |
| `minutes` | number (0 or more) | no |

Cases (2):

- `call-host/event-meeting-ended-minutes.json`: A small meeting ended after 12.5 minutes
- `call-host/event-meeting-ended.json`: A small meeting ended

<details><summary>Example: `call-host/event-meeting-ended-minutes.json`</summary>

```json
{
  "v": 2,
  "id": "1764720000000-5",
  "tenant": "acme",
  "type": "meeting.ended",
  "at": 1764720000000,
  "data": {
    "callId": "mtg_f50-2",
    "people": [
      "emp_Ana-01",
      "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f"
    ],
    "context": null,
    "minutes": 12.5
  }
}
```

</details>

#### Event `meeting.added`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `callId` | string (1 to 100 characters) | yes |
| `from` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `to` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `people` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) (1 to 4 items) | yes |
| `context` | object or null | yes |
| `groupId` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null | no |
| `link` | boolean | no |

Cases (1):

- `call-host/event-meeting-added.json`: Cara was rung to a small meeting: the host pushes it to her when she is away

<details><summary>Example: `call-host/event-meeting-added.json`</summary>

```json
{
  "v": 2,
  "id": "1764460800000-1",
  "tenant": "acme",
  "type": "meeting.added",
  "at": 1764460800000,
  "data": {
    "callId": "mtg_f50-2",
    "from": "emp_Ana-01",
    "to": "1042",
    "people": [
      "emp_Ana-01",
      "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
      "1042"
    ],
    "context": null
  }
}
```

</details>

#### Event `budget.level`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `tenant` | string (1 to 40 characters) | yes |
| `kind` | `"turn"`, `"sfu"` | yes |
| `level` | `"ok"`, `"warn"`, `"stopped"` | yes |
| `scope` | `"tenant"`, `"deployment"` | no |
| `month` | string (matching `^\d{4}-(0[1-9]\|1[0-2])$`) | no |
| `used` | integer (0 or more) | no |
| `limit` | integer (0 or more) | no |
| `line` | string (at most 1000 characters) | no |

Cases (3):

- `call-host/event-budget-level-deployment.json`: 80 % of the deployment's Cloudflare allowance: every tenant is told
- `call-host/event-budget-level-share.json`: The tenant's own TURN share is spent: its calls use the fallback relays until the 1st
- `call-host/event-budget-level.json`: A relay budget crossed a level: the host sends the warning mail

<details><summary>Example: `call-host/event-budget-level-deployment.json`</summary>

```json
{
  "v": 2,
  "id": "1764720000000-3",
  "tenant": "acme",
  "type": "budget.level",
  "at": 1764720000000,
  "data": {
    "tenant": "acme",
    "kind": "turn",
    "level": "warn",
    "scope": "deployment",
    "month": "2026-12",
    "used": 640000000000,
    "limit": 800000000000
  }
}
```

</details>

#### Event `usage.level`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `tenant` | string (1 to 40 characters) | yes |
| `item` | `"messages"`, `"conversations"`, `"calls"`, `"callMinutes"`, `"rooms"`, `"roomMinutes"`, `"pushSends"`, `"notices"`, `"storageBytes"`, `"turnBytes"`, `"sfuBytes"` | yes |
| `level` | `"warn"`, `"over"` | yes |
| `month` | string (matching `^\d{4}-(0[1-9]\|1[0-2])$`) | yes |
| `used` | integer (0 or more) | yes |
| `limit` | integer (0 or more) | yes |

Cases (2):

- `call-host/event-usage-level-over.json`: The month's stored bytes reached their limit: the host tells its admin (nothing is stopped)
- `call-host/event-usage-level-warn.json`: 80 % of the month's messages: the host tells its admin

<details><summary>Example: `call-host/event-usage-level-over.json`</summary>

```json
{
  "v": 2,
  "id": "1764720000000-1",
  "tenant": "acme",
  "type": "usage.level",
  "at": 1764720000000,
  "data": {
    "tenant": "acme",
    "item": "storageBytes",
    "level": "over",
    "month": "2026-12",
    "used": 5000000000,
    "limit": 5000000000
  }
}
```

</details>

#### Event `room.scheduled`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `room` | string (matching `^[A-Za-z0-9_-]{22}$`) | yes |
| `host` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `kind` | `"hd"`, `"link"` | yes |
| `title` | string (1 to 200 characters) | yes |
| `startsAt` | integer (0 or more) or null | yes |
| `minutes` | integer (1 to 1440) | yes |
| `sequence` | integer (0 or more) | yes |
| `people` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 500 items) | yes |

Cases (1):

- `call-host/event-room-scheduled.json`: Ana made a meeting: the host mails Ben and writes the calendars

<details><summary>Example: `call-host/event-room-scheduled.json`</summary>

```json
{
  "v": 2,
  "id": "1764460800000-1",
  "tenant": "acme",
  "type": "room.scheduled",
  "at": 1764460800000,
  "data": {
    "room": "room0000000000000000r1",
    "host": "emp_Ana-01",
    "kind": "hd",
    "title": "Weekly review",
    "startsAt": 1764547200000,
    "minutes": 60,
    "sequence": 0,
    "people": [
      "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f"
    ]
  }
}
```

</details>

#### Event `room.changed`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `room` | string (matching `^[A-Za-z0-9_-]{22}$`) | yes |
| `host` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `kind` | `"hd"`, `"link"` | yes |
| `title` | string (1 to 200 characters) | yes |
| `startsAt` | integer (0 or more) or null | yes |
| `minutes` | integer (1 to 1440) | yes |
| `sequence` | integer (0 or more) | yes |
| `people` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 500 items) | yes |
| `added` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 500 items) | yes |
| `removed` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 500 items) | yes |
| `moved` | boolean | yes |

Cases (1):

- `call-host/event-room-changed.json`: Ana moved her meeting an hour and invited Cara

<details><summary>Example: `call-host/event-room-changed.json`</summary>

```json
{
  "v": 2,
  "id": "1764460800000-2",
  "tenant": "acme",
  "type": "room.changed",
  "at": 1764460800000,
  "data": {
    "room": "room0000000000000000r1",
    "host": "emp_Ana-01",
    "kind": "hd",
    "title": "Weekly review",
    "startsAt": 1764550800000,
    "minutes": 60,
    "sequence": 1,
    "people": [
      "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
      "1042"
    ],
    "added": [
      "1042"
    ],
    "removed": [],
    "moved": true
  }
}
```

</details>

#### Event `room.cancelled`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `room` | string (matching `^[A-Za-z0-9_-]{22}$`) | yes |
| `host` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `kind` | `"hd"`, `"link"` | yes |
| `title` | string (1 to 200 characters) | yes |
| `startsAt` | integer (0 or more) or null | yes |
| `minutes` | integer (1 to 1440) | yes |
| `sequence` | integer (0 or more) | yes |
| `people` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 500 items) | yes |

Cases (1):

- `call-host/event-room-cancelled.json`: Ana cancelled her meeting

<details><summary>Example: `call-host/event-room-cancelled.json`</summary>

```json
{
  "v": 2,
  "id": "1764460800000-3",
  "tenant": "acme",
  "type": "room.cancelled",
  "at": 1764460800000,
  "data": {
    "room": "room0000000000000000r1",
    "host": "emp_Ana-01",
    "kind": "hd",
    "title": "Weekly review",
    "startsAt": 1764547200000,
    "minutes": 60,
    "sequence": 2,
    "people": [
      "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
      "1042"
    ]
  }
}
```

</details>

#### Event `room.deleted`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `room` | string (matching `^[A-Za-z0-9_-]{22}$`) | yes |
| `host` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `people` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 500 items) | yes |

Cases (1):

- `call-host/event-room-deleted.json`: The meeting is gone (deleted by its host, or 30 days after its end)

<details><summary>Example: `call-host/event-room-deleted.json`</summary>

```json
{
  "v": 2,
  "id": "1764460800000-4",
  "tenant": "acme",
  "type": "room.deleted",
  "at": 1764460800000,
  "data": {
    "room": "room0000000000000000r1",
    "host": "emp_Ana-01",
    "people": [
      "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
      "1042"
    ]
  }
}
```

</details>

#### Event `room.reminder`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `room` | string (matching `^[A-Za-z0-9_-]{22}$`) | yes |
| `host` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `kind` | `"hd"`, `"link"` | yes |
| `title` | string (1 to 200 characters) | yes |
| `startsAt` | integer (0 or more) or null | yes |
| `minutes` | integer (1 to 1440) | yes |
| `sequence` | integer (0 or more) | yes |
| `due` | `"day"`, `"soon"` | yes |
| `people` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 500 items) | yes |

Cases (1):

- `call-host/event-room-reminder.json`: The meeting starts in a quarter of an hour

<details><summary>Example: `call-host/event-room-reminder.json`</summary>

```json
{
  "v": 2,
  "id": "1764460800000-5",
  "tenant": "acme",
  "type": "room.reminder",
  "at": 1764460800000,
  "data": {
    "room": "room0000000000000000r1",
    "host": "emp_Ana-01",
    "kind": "hd",
    "title": "Weekly review",
    "startsAt": 1764547200000,
    "minutes": 60,
    "sequence": 0,
    "due": "soon",
    "people": [
      "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f"
    ]
  }
}
```

</details>

#### Event `room.started`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `room` | string (matching `^[A-Za-z0-9_-]{22}$`) | yes |
| `host` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `kind` | `"hd"`, `"link"` | yes |
| `at` | integer (0 or more) | yes |

Cases (1):

- `call-host/event-room-started.json`: Ana opened the meeting

<details><summary>Example: `call-host/event-room-started.json`</summary>

```json
{
  "v": 2,
  "id": "1764460800000-6",
  "tenant": "acme",
  "type": "room.started",
  "at": 1764460800000,
  "data": {
    "room": "room0000000000000000r1",
    "host": "emp_Ana-01",
    "kind": "hd",
    "at": 1764460800000
  }
}
```

</details>

#### Event `room.joined`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `room` | string (matching `^[A-Za-z0-9_-]{22}$`) | yes |
| `person` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) | yes |
| `guest` | boolean | yes |
| `at` | integer (0 or more) | yes |

Cases (1):

- `call-host/event-room-joined.json`: A guest was let in

<details><summary>Example: `call-host/event-room-joined.json`</summary>

```json
{
  "v": 2,
  "id": "1764460800000-7",
  "tenant": "acme",
  "type": "room.joined",
  "at": 1764460800000,
  "data": {
    "room": "room0000000000000000r1",
    "person": "guest_Gus_e05-",
    "guest": true,
    "at": 1764460800000
  }
}
```

</details>

#### Event `room.left`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `room` | string (matching `^[A-Za-z0-9_-]{22}$`) | yes |
| `person` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or guest id (`guest_` and 1 to 58 of `A-Z a-z 0-9 _ -`) | yes |
| `how` | `"left"`, `"removed"`, `"denied"`, `"lobbied"`, `"lapsed"`, `"ended"` | yes |
| `at` | integer (0 or more) | yes |

Cases (1):

- `call-host/event-room-left.json`: Ben was put out of the meeting: it leaves his connected calendar

<details><summary>Example: `call-host/event-room-left.json`</summary>

```json
{
  "v": 2,
  "id": "1764460800000-8",
  "tenant": "acme",
  "type": "room.left",
  "at": 1764460800000,
  "data": {
    "room": "room0000000000000000r1",
    "person": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "how": "removed",
    "at": 1764460800000
  }
}
```

</details>

#### Event `room.ended`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `room` | string (matching `^[A-Za-z0-9_-]{22}$`) | yes |
| `host` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `kind` | `"hd"`, `"link"` | yes |
| `reason` | string (1 to 50 characters) | yes |
| `startedAt` | integer (0 or more) or null | yes |
| `endedAt` | integer (0 or more) | yes |
| `people` | integer (0 or more) | yes |
| `relayed` | integer (0 or more) | yes |
| `personMinutes` | integer (0 or more) | no |

Cases (2):

- `call-host/event-room-ended-minutes.json`: The meeting ended: three people for an hour, 180 person-minutes
- `call-host/event-room-ended.json`: The meeting ended

<details><summary>Example: `call-host/event-room-ended-minutes.json`</summary>

```json
{
  "v": 2,
  "id": "1764720000000-4",
  "tenant": "acme",
  "type": "room.ended",
  "at": 1764720000000,
  "data": {
    "room": "room0000000000000000r1",
    "host": "emp_Ana-01",
    "kind": "hd",
    "reason": "ended",
    "startedAt": 1764716400000,
    "endedAt": 1764720000000,
    "people": 3,
    "relayed": 0,
    "personMinutes": 180
  }
}
```

</details>

#### Event `recap.wanted`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `room` | string (matching `^[A-Za-z0-9_-]{22}$`) | yes |
| `host` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `lines` | integer (0 or more) | yes |

Cases (1):

- `call-host/event-recap-wanted.json`: The transcript's recap is wanted: the host reads the lines and writes it

<details><summary>Example: `call-host/event-recap-wanted.json`</summary>

```json
{
  "v": 2,
  "id": "1764460800000-10",
  "tenant": "acme",
  "type": "recap.wanted",
  "at": 1764460800000,
  "data": {
    "room": "room0000000000000000r1",
    "host": "emp_Ana-01",
    "lines": 2
  }
}
```

</details>

#### Event `quiet.released`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `held` | integer (0 or more) | yes |

Cases (1):

- `call-host/event-quiet-released.json`: Ben's quiet hours ended: the three notifications held for him went in one summary

<details><summary>Example: `call-host/event-quiet-released.json`</summary>

```json
{
  "v": 2,
  "id": "1764482820000-0",
  "tenant": "acme",
  "type": "quiet.released",
  "at": 1764482820000,
  "data": {
    "user": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "held": 3
  }
}
```

</details>

#### Event `tenant.status`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `tenant` | string (1 to 40 characters) | yes |
| `status` | `"pending"`, `"active"`, `"suspended"` | yes |
| `at` | integer (0 or more) | yes |
| `reason` | string (1 to 1000 characters) or null | yes |

Cases (2):

- `call-host/event-tenant-status-active.json`: The tenant is active again: pages and phones come back at their next try
- `call-host/event-tenant-status-suspended.json`: The tenant is suspended: the last event its host is told until it is active again

<details><summary>Example: `call-host/event-tenant-status-active.json`</summary>

```json
{
  "v": 2,
  "id": "1765026000000-0",
  "tenant": "acme",
  "type": "tenant.status",
  "at": 1765026000000,
  "data": {
    "tenant": "acme",
    "status": "active",
    "at": 1765026000000,
    "reason": null
  }
}
```

</details>
<!-- end generated -->
