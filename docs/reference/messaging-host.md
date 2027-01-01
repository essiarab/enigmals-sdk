# Messaging's host interface

What the messaging service and your app's server say to each other. Messages are end-to-end
encrypted: neither the service nor your server ever reads a person's words. Your server decides
**who may be in a conversation** (the callback `converse`), optionally **what a new message's
notification says** (`notify`), writes **system lines** (a type and its data, which each device
words in its own language) and is told of messages as **metadata** (who, when, how large).

It shares the calls' tenant, secret and tokens ([call-host.md](call-host.md#tokens)): the host token
for the callbacks, the admin token for the host API. The code is
`@essiarab/enigmals-host/messaging/contract`, the cases are
`@essiarab/enigmals-host/fixtures/messaging-host/` and [the host check](host-check.md) asks your
server every callback case. Version rules: [versions.md](versions.md).

<!-- generated: messaging-host-version -->
This is version 2.13 (a host of 2.0 or 2.1 or 2.2 or 2.3 or 2.4 or 2.5 or 2.6 or 2.7 or 2.8 or 2.9 or 2.10 or 2.11 or 2.12 is still served: a minor version only adds). Every message says `v: 2`.
<!-- end generated -->

## Conversations are named by your keys

You name each conversation with a key of your own, 1 to 200 characters: `dm:<id>:<id>` for two
people (ids sorted), `group:<id>` for a group, anything your app needs. Its `context` is yours too
(the one your `converse` answers is kept); a direct conversation's `pair` is its two people's ids,
as a list ordered by their bytes. A page opens a conversation
by its key; the service asks your `converse` who is in it the first time, and again when the
answer's lease ends (`policy.leaseS`), never for each message. When the roster changes on your side
(someone joins, leaves or is removed), tell the service with the host API's `conversations` call,
with a `rosterRev` higher than the last; an older statement is ignored.

## The callbacks: the service asks your server

`POST <your door>/internal/msg-host/v2/<name>`, a JSON body, the host token in
`Authorization: Bearer`, a 2-second limit, one more try on a connection failure only.

- `converse`: may this person open this conversation, and who is in it? Allowed: the whole roster
  (`members[]` with each one's `state`, what they `can` do, and from where they read), its `kind`
  (`direct` with its `pair`, or `group`) and its `policy`. Refused: exactly
  `{ "v": 2, "allow": false }`, whatever the reason, with no other field.
- `notify` (only for a tenant whose notifications the service sends): for one new message, who of
  its members should be notified, and in which words (`title`, `body`, `tag`) and what a tap opens
  (`url`, your locator; absent, your app chooses). The service
  waits 2.5 seconds for it, then sends its defaults. Your words, in each reader's language; never
  the message's words, which you do not have.

`createDoor({ area: 'messaging', tenants, tenant, answers, logger })` of
`@essiarab/enigmals-host/door` (from 0.16.0) checks the host token, holds the request and your
answer to the contract and answers the refusals (`refused` 401, `not_found` 404, `invalid` 400,
`unavailable` 503 for an answer that failed); you give `converse` and `notify`.

## The host API: your server asks the service

`<method> <the service>/internal/msg/v2/<name>`, with an admin token in `Authorization: Bearer`. A
`GET` or `DELETE` carries its fields in the query string, a `PUT` or `POST` as a JSON body. A refusal
is an HTTP status with `{ "v": 2, "code": "<code>" }`. The host kit's client does all of this:

```js
const { createApiClient } = require('@essiarab/enigmals-host/messaging/client');
const { signAdminToken } = require('@essiarab/enigmals-host/calls/tokens');

const api = createApiClient({ url: process.env.ENIGMALS_INTERNAL_URL, token: () => signAdminToken(tenant) });
// a system line in a group: its type and data, worded by each reader's device
await api.ask('messages', { v: 2, key: `group:${groupId}`, clientId: `joined-${userId}`, system: { type: 'joined', data: { user: userId } } });
```

`status` tells which version of each host API the service serves and every call it knows
(`interfaces`): read it before you use a call that came in a later version.

**Reports** are the one place a message's words reach your server: a person who reports
messages has their own device give the service the keys of the messages they chose; the service
opens exactly those and keeps them as a record, and your server collects them with
`reports/evidence` by the reference the device gave it.

## The events: the service tells your server

One stream per tenant in the service's Redis, `cs:msg:<tenant>`, kept for a day at most. The entries
are signed under your tenant's secret as the calls' are. The host kit reads it for you, as one
consumer group of your processes:

```js
const { createReader } = require('@essiarab/enigmals-host/messaging/reader');

const reader = createReader({
  client: redis.duplicate(),               // a connected client of the service's Redis, the reader's own
  tenant: 'acme',
  secrets: () => [secret, previousSecret].filter(Boolean),
  take: async (event) => { /* event: { v, id, tenant, type, at, data }; idempotent by event.id */ },
  group: 'acme-server', consumer: `acme-server-${process.pid}`,
  logger: console                              // anything with error, warn, info and debug
});
await reader.start();
setInterval(() => reader.tick(), 60_000);      // claims what a stopped process left
// at shutdown: await reader.stop(() => client.quit());
```

An entry that is not signed, or not inside the contract, is acknowledged and dropped; a `take` that
fails is tried again, five times at most.

From 0.18.0 the handler table and the reader's start and stop are the host kit's too:
`createHostEvents({ checkEvent, store, logger, label: 'messaging' })` of
`@essiarab/enigmals-host/events` (with this contract's `checkEvent`) and
`startReader({ area: 'messaging', connect, tenant, secrets, take, group })` of
`@essiarab/enigmals-host/readers`, as [call-host.md](call-host.md#the-events-the-service-tells-your-server) shows.

## Every callback, call and event

Made from the contract; see [how](README.md#how-these-documents-are-made).

<!-- generated: messaging-host -->
### Callbacks

| Name | Where | Since |
| :--- | :--- | :--- |
| [`converse`](#callback-converse) | POST <host>/internal/msg-host/v2/converse | 2.0 |
| [`notify`](#callback-notify) | POST <host>/internal/msg-host/v2/notify | 2.0 |
| [`group`](#callback-group) | POST <host>/internal/msg-host/v2/group | 2.4 |

#### Callback `converse`

`POST <host>/internal/msg-host/v2/converse`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `from` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `key` | string (1 to 200 characters) | yes |
| `context` | object or null | no |

Answer:

| Field | Type | Required | When |
| :--- | :--- | :--- | :--- |
| `v` | `2` | yes | `v` is `2`, `allow` is `true` |
| `allow` | `true` | yes | `v` is `2`, `allow` is `true` |
| `key` | string (1 to 200 characters) | yes | `v` is `2`, `allow` is `true` |
| `kind` | `"direct"`, `"group"` | yes | `v` is `2`, `allow` is `true` |
| `pair` | list of 2: id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | no | `v` is `2`, `allow` is `true` |
| `members` | list of object (1 to 512 items) | yes | `v` is `2`, `allow` is `true` |
| `members[].id` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes | `v` is `2`, `allow` is `true` |
| `members[].state` | `"in"`, `"invited"`, `"left"`, `"removed"` | yes | `v` is `2`, `allow` is `true` |
| `members[].can` | list of `"send"`, `"attach"`, `"pin"`, `"moderate"`, `"timer"` (at most 5 items) | yes | `v` is `2`, `allow` is `true` |
| `members[].from` | `"start"`, `"now"` | yes | `v` is `2`, `allow` is `true` |
| `members[].until` | `"now"` | no | `v` is `2`, `allow` is `true` |
| `members[].share` | integer (0 or more) | no | `v` is `2`, `allow` is `true` |
| `members[].quiet` | boolean | no | `v` is `2`, `allow` is `true` |
| `members[].history` | boolean | no | `v` is `2`, `allow` is `true` |
| `members[].locate` | list of `"standing"`, `"live"`, `"once"` (1 to 3 items) | no | `v` is `2`, `allow` is `true` |
| `members[].away` | object | no | `v` is `2`, `allow` is `true` |
| `members[].away.everyS` | `0` or integer (1800 to 14400) | yes | `v` is `2`, `allow` is `true` |
| `members[].rouse` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 512 items) | no | `v` is `2`, `allow` is `true` |
| `context` | object or null | yes | `v` is `2`, `allow` is `true` |
| `policy` | object | yes | `v` is `2`, `allow` is `true` |
| `policy.maxMembers` | integer (2 to 256) | yes | `v` is `2`, `allow` is `true` |
| `policy.leaseS` | integer (60 or more) | yes | `v` is `2`, `allow` is `true` |
| `rosterRev` | integer (0 or more) | yes | `v` is `2`, `allow` is `true` |
| `v` | `2` | yes | `v` is `2`, `allow` is `false` |
| `allow` | `false` | yes | `v` is `2`, `allow` is `false` |

Cases (21):

- `messaging-host/converse-admin.json`: Eve, an administrator, opens a support conversation with Ben
- `messaging-host/converse-away.json`: A trip of three: Ben's phone gives his place with the app closed, once an hour and when Ana asks
- `messaging-host/converse-blocked.json`: Dan opens a conversation with Ben, who blocked him: refused, nothing else said
- `messaging-host/converse-class.json`: Ana opens her class: 22 people in (above the 20 of live hints), Ana and Ben moderate
- `messaging-host/converse-colleague.json`: Ana opens her conversation with Cara, a colleague of her team
- `messaging-host/converse-contact.json`: Dan opens his direct conversation with Ana, whom he may reach
- `messaging-host/converse-demo.json`: Gus, a demo account, opens his order's chat with Ana: he may send, never attach
- `messaging-host/converse-direct-allowed.json`: Ben opens his direct conversation with Ana: allowed because they share an order
- `messaging-host/converse-group.json`: Ana opens her group: Ana, Ben and Cara joined, Dan invited (he reads nothing until he accepts)
- `messaging-host/converse-handover.json`: Cara took Ben's conversation over from Ana: Cara and Ben in, Ana left at the hand-over
- `messaging-host/converse-history.json`: Two children's chat that a parent of each reads along; the father of one was added later, and reads it from the beginning
- `messaging-host/converse-large.json`: Ana opens her year group: 256 people in, four who left and still read up to then; Ana and Ben moderate
- `messaging-host/converse-locate.json`: A trip of three: Ana and Ben may share where they are, Cara may not
- `messaging-host/converse-not-member.json`: Dan opens Ana and Ben's order's chat: refused
- `messaging-host/converse-order-and-direct.json`: Dan opens his order's chat with Ana, whom he may also reach directly
- `messaging-host/converse-order-other-side.json`: Ben opens the same chat first: the same roster
- `messaging-host/converse-order.json`: Ana opens her chat with Ben about an order they share: the pair, both may send and attach
- `messaging-host/converse-quiet-reader.json`: Two children's chat that a parent of each reads along: the parents are quiet
- `messaging-host/converse-second-order.json`: Ana and Ben share a second order: a conversation of its own
- `messaging-host/converse-suspended.json`: Finn, whose account is suspended, opens a conversation with Ana: refused
- `messaging-host/converse-timer.json`: A team's group whose lead may say after how long its messages go

<details><summary>Example: `messaging-host/converse-admin.json`</summary>

```json
{
  "request": {
    "v": 2,
    "from": "Eve_0123456789-abcdefghijklmnopqrstuvwxyz-ABCDEFGHIJKLMNOPQRSTUV",
    "key": "dm:8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f:Eve_0123456789-abcdefghijklmnopqrstuvwxyz-ABCDEFGHIJKLMNOPQRSTUV"
  },
  "answer": {
    "v": 2,
    "allow": true,
    "key": "dm:8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f:Eve_0123456789-abcdefghijklmnopqrstuvwxyz-ABCDEFGHIJKLMNOPQRSTUV",
    "kind": "direct",
    "pair": [
      "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
      "Eve_0123456789-abcdefghijklmnopqrstuvwxyz-ABCDEFGHIJKLMNOPQRSTUV"
    ],
    "members": [
      {
        "id": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
        "state": "in",
        "can": [
          "send",
          "attach"
        ],
        "from": "start"
      },
      {
        "id": "Eve_0123456789-abcdefghijklmnopqrstuvwxyz-ABCDEFGHIJKLMNOPQRSTUV",
        "state": "in",
        "can": [
          "send",
          "attach"
        ],
        "from": "start"
      }
    ],
    "context": null,
    "policy": {
      "maxMembers": 2,
      "leaseS": 86400
    },
    "rosterRev": 1764460800000
  }
}
```

</details>

#### Callback `notify`

`POST <host>/internal/msg-host/v2/notify`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `conv` | id (1 to 64 of `A-Z a-z 0-9 _ -`) | yes |
| `key` | string (1 to 200 characters) | yes |
| `kind` | `"direct"`, `"group"` | yes |
| `context` | object or null | yes |
| `from` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `to` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (1 to 20 items) | yes |
| `shown` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 20 items) | no |
| `message` | object | yes |
| `message.id` | id (1 to 64 of `A-Z a-z 0-9 _ -`) | yes |
| `message.seq` | integer (1 or more) | yes |
| `message.at` | integer (0 or more) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `people` | list of object (at most 20 items) | yes |
| `people[].id` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `people[].allow` | boolean | yes |
| `people[].title` | string (1 to 80 characters) | no |
| `people[].body` | string (1 to 160 characters) | no |
| `people[].url` | string (1 to 500 characters) | no |
| `people[].tag` | string (1 to 64 characters) | no |
| `people[].badge` | boolean | no |
| `people[].person` | id (1 to 64 of `A-Z a-z 0-9 _ -`) | no |
| `people[].group` | id (1 to 64 of `A-Z a-z 0-9 _ -`) | no |
| `people[].hold` | boolean | no |

Cases (11):

- `messaging-host/notify-away.json`: Ana wrote to Ben, who has no Acme page on screen: Ben may be notified, in Acme's words and his language, on today's tag and page
- `messaging-host/notify-blind.json`: Ben, shown blind to Cara, wrote in the group: Cara may be notified, and her phone names nobody
- `messaging-host/notify-demo.json`: Ana wrote to Gus, a demo account: notified, with no count on the app's icon
- `messaging-host/notify-group-blocked.json`: Dan, who joined the group, wrote in it: Ben, who blocked him, is never notified of him; Ana and Cara are
- `messaging-host/notify-group-person.json`: Ben wrote in the group again: Ana and Cara may be notified, and their phones may name Ben and the group
- `messaging-host/notify-group.json`: Ben wrote in the group: Ana and Cara may be notified, each in her own language, on the group's tag and page
- `messaging-host/notify-hold-off.json`: Ana wrote to Ben inside his quiet hours, and she is his favourite: the host lets it through
- `messaging-host/notify-on-screen.json`: Ben wrote to Ana, who has a page of Acme on screen: she sees it there, no notification
- `messaging-host/notify-person.json`: Ana wrote to Ben again: Ben may be notified, and his phone may name Ana (her photo and name, resolved on the phone)
- `messaging-host/notify-quiet-hours.json`: Ana wrote to Dan inside his quiet hours: held, Acme tells him in its summary when they end
- `messaging-host/notify-shown.json`: Ben wrote to Ana and Cara; the service says Ana has a page on screen: only Cara is notified

<details><summary>Example: `messaging-host/notify-away.json`</summary>

```json
{
  "request": {
    "v": 2,
    "conv": "665000000000000000000c90",
    "key": "order:A-1042:8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "kind": "direct",
    "context": {
      "order": "A-1042"
    },
    "from": "emp_Ana-01",
    "to": [
      "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f"
    ],
    "message": {
      "id": "665000000000000000000d93",
      "seq": 2,
      "at": 1764460860000
    }
  },
  "answer": {
    "v": 2,
    "people": [
      {
        "id": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
        "allow": true,
        "title": "Ana Fixture",
        "body": "Nieuw bericht",
        "url": "orders/A-1042/chat",
        "tag": "chat-emp_Ana-01-A-1042"
      }
    ]
  }
}
```

</details>

#### Callback `group`

`POST <host>/internal/msg-host/v2/group`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `from` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `action` | `"create"`, `"invite"`, `"accept"` | yes |
| `add` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (1 to 19 items) | yes |
| `alongside` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 20 items) | yes |
| `group` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | no |
| `alongsideCount` | integer (0 or more) | no |
| `companions` | list of object (at most 512 items) | no |
| `companions[].user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `companions[].with` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 512 items) | yes |
| `companions[].along` | boolean | no |
| `companions[].history` | boolean | no |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `allow` | boolean | yes |
| `companions` | list of object (at most 256 items) | no |
| `companions[].user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `companions[].with` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 512 items) | yes |
| `companions[].along` | boolean | no |
| `companions[].history` | boolean | no |

Or `null` (over HTTP: a 404 with no body), for none.

Cases (7):

- `messaging-host/group-accept-companions.json`: Cara accepts: the host says again who comes with her today
- `messaging-host/group-accept.json`: Dan accepts Ana's invitation: the host is asked again whether he may come in beside those in it now
- `messaging-host/group-create-companions.json`: Dan, a child, makes a group with Ben and Cara: his mother and his father come with him, Cara's mother with her
- `messaging-host/group-create.json`: Ana makes a group with Ben and Cara: the host allows it
- `messaging-host/group-invite-blocked.json`: Ana asks Dan into the group where Ben is: Dan blocked Ben, so the host refuses
- `messaging-host/group-invite-companions.json`: Ben asks Cara, a child, beside Dan and his parents: her mother comes with her, and so does Dan's father
- `messaging-host/group-invite-large.json`: Ben, an admin, asks Dan into a group of 40: `alongside` is empty and `alongsideCount` says 40

<details><summary>Example: `messaging-host/group-accept-companions.json`</summary>

```json
{
  "request": {
    "v": 2,
    "from": "1042",
    "action": "accept",
    "add": [
      "1042"
    ],
    "alongside": [
      "a",
      "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f"
    ],
    "group": "team-8",
    "companions": [
      {
        "user": "emp_ana-01",
        "with": [
          "a"
        ],
        "along": true
      },
      {
        "user": "-gus_",
        "with": [
          "a"
        ],
        "along": true
      },
      {
        "user": "_cleo-",
        "with": [
          "1042"
        ],
        "along": true
      }
    ]
  },
  "answer": {
    "v": 2,
    "allow": true,
    "companions": [
      {
        "user": "_cleo-",
        "with": [
          "1042"
        ],
        "along": true
      }
    ]
  }
}
```

</details>

### Host API

| Name | Where | Since |
| :--- | :--- | :--- |
| [`conversations`](#call-conversations) | PUT /internal/msg/v2/conversations | 2.0 |
| [`pairs/revoke`](#call-pairsrevoke) | POST /internal/msg/v2/pairs/revoke | 2.0 |
| [`messages`](#call-messages) | POST /internal/msg/v2/messages | 2.0 |
| [`locations`](#call-locations) | POST /internal/msg/v2/locations | 2.9 |
| [`locations/stop`](#call-locationsstop) | POST /internal/msg/v2/locations/stop | 2.9 |
| [`typing`](#call-typing) | POST /internal/msg/v2/typing | 2.0 |
| [`messages/remove`](#call-messagesremove) | POST /internal/msg/v2/messages/remove | 2.0 |
| [`conversations/remove`](#call-conversationsremove) | POST /internal/msg/v2/conversations/remove | 2.0 |
| [`conversations/list`](#call-conversationslist) | GET /internal/msg/v2/conversations/list?<fields> | 2.0 |
| [`conversations/state`](#call-conversationsstate) | POST /internal/msg/v2/conversations/state | 2.0 |
| [`unread`](#call-unread) | GET /internal/msg/v2/unread?<fields> | 2.0 |
| [`reports/evidence`](#call-reportsevidence) | GET /internal/msg/v2/reports/evidence?<fields> | 2.0 |
| [`reports/remove`](#call-reportsremove) | POST /internal/msg/v2/reports/remove | 2.0 |
| [`reports/file`](#call-reportsfile) | GET /internal/msg/v2/reports/file?<fields> | 2.0 |
| [`users/export`](#call-usersexport) | GET /internal/msg/v2/users/export?<fields> | 2.0 |
| [`users/delete`](#call-usersdelete) | DELETE /internal/msg/v2/users/delete?<fields> | 2.0 |
| [`groups`](#call-groups) | PUT /internal/msg/v2/groups | 2.4 |
| [`groups/remove`](#call-groupsremove) | POST /internal/msg/v2/groups/remove | 2.4 |
| [`groups/get`](#call-groupsget) | GET /internal/msg/v2/groups/get?<fields> | 2.5 |
| [`groups/of`](#call-groupsof) | POST /internal/msg/v2/groups/of | 2.5 |
| [`admin/messaging`](#call-adminmessaging) | GET /internal/msg/v2/admin/messaging?<fields> | 2.0 |
| [`alerts/devices`](#call-alertsdevices) | PUT /internal/msg/v2/alerts/devices | 2.0 |
| [`status`](#call-status) | GET /internal/msg/v2/status?<fields> | 2.0 |

#### Call `conversations`

`PUT /internal/msg/v2/conversations`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `key` | string (1 to 200 characters) | yes |
| `kind` | `"direct"`, `"group"` | yes |
| `pair` | list of 2: id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`), id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | no |
| `members` | list of object (1 to 512 items) | yes |
| `members[].id` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `members[].state` | `"in"`, `"invited"`, `"left"`, `"removed"` | yes |
| `members[].can` | list of `"send"`, `"attach"`, `"pin"`, `"moderate"`, `"timer"` (at most 5 items) | yes |
| `members[].from` | `"start"`, `"now"` | yes |
| `members[].until` | `"now"` | no |
| `members[].share` | integer (0 or more) | no |
| `members[].quiet` | boolean | no |
| `members[].history` | boolean | no |
| `members[].locate` | list of `"standing"`, `"live"`, `"once"` (1 to 3 items) | no |
| `members[].away` | object | no |
| `members[].away.everyS` | `0` or integer (1800 to 14400) | yes |
| `members[].rouse` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 512 items) | no |
| `context` | object or null | yes |
| `policy` | object | yes |
| `policy.maxMembers` | integer (2 to 256) | yes |
| `policy.leaseS` | integer (60 or more) | yes |
| `rosterRev` | integer (0 or more) | yes |
| `closed` | boolean | no |
| `quiet` | boolean | no |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `id` | id (1 to 64 of `A-Z a-z 0-9 _ -`) | yes |
| `seq` | integer (0 or more) | yes |
| `ignored` | boolean | no |

Cases (5):

- `messaging-host/api-conversations-closed.json`: The pair's order was closed: the conversation is closed, both told
- `messaging-host/api-conversations-invite.json`: Dan accepted the group's invitation: the whole roster, Dan in and reading from now
- `messaging-host/api-conversations-large.json`: Acme states a class of 60: the conversation is made, nothing written in it yet
- `messaging-host/api-conversations-older.json`: A roster older than the one held: ignored
- `messaging-host/api-conversations-share.json`: Ana handed Ben's conversation to Cara: Cara in from the start, Ana left and sharing the history's keys with her for a week (`share`)

<details><summary>Example: `messaging-host/api-conversations-closed.json`</summary>

```json
{
  "request": {
    "v": 2,
    "key": "order:A-1042:8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "kind": "direct",
    "pair": [
      "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
      "emp_Ana-01"
    ],
    "members": [
      {
        "id": "emp_Ana-01",
        "state": "in",
        "can": [
          "send",
          "attach"
        ],
        "from": "start"
      },
      {
        "id": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
        "state": "in",
        "can": [
          "send",
          "attach"
        ],
        "from": "start"
      }
    ],
    "context": {
      "order": "A-1042"
    },
    "policy": {
      "maxMembers": 2,
      "leaseS": 86400
    },
    "rosterRev": 1764460860000,
    "closed": true
  },
  "answer": {
    "v": 2,
    "id": "665000000000000000000c90",
    "seq": 6
  }
}
```

</details>

#### Call `pairs/revoke`

`POST /internal/msg/v2/pairs/revoke`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `a` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `b` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `closed` | integer (0 or more) | yes |

Cases (1):

- `messaging-host/api-pairs-revoke.json`: Ben blocked Ana: every direct conversation of the two is closed, quietly

<details><summary>Example: `messaging-host/api-pairs-revoke.json`</summary>

```json
{
  "request": {
    "v": 2,
    "a": "emp_Ana-01",
    "b": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f"
  },
  "answer": {
    "v": 2,
    "closed": 2
  }
}
```

</details>

#### Call `messages`

`POST /internal/msg/v2/messages`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `key` | string (1 to 200 characters) | yes |
| `clientId` | string (1 to 200 characters) | yes |
| `system` | object | yes |
| `system.type` | string (1 to 50 characters) | yes |
| `system.data` | object | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `id` | id (1 to 64 of `A-Z a-z 0-9 _ -`) | yes |
| `seq` | integer (1 or more) | yes |
| `dup` | boolean | no |

Cases (3):

- `messaging-host/api-messages-system-again.json`: The same missed call told again: the line already written, not a second
- `messaging-host/api-messages-system.json`: A missed call, written once in the conversation as a system line (a type and its data, never words)
- `messaging-host/api-messages-unknown-key.json`: A system line for a conversation the service does not hold: the host states it first

<details><summary>Example: `messaging-host/api-messages-system-again.json`</summary>

```json
{
  "request": {
    "v": 2,
    "key": "order:A-1042:8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "clientId": "missed-call:call-fixture-2",
    "system": {
      "type": "missed-call",
      "data": {
        "callId": "call-fixture-2",
        "from": "emp_Ana-01"
      }
    }
  },
  "answer": {
    "v": 2,
    "id": "665000000000000000000d91",
    "seq": 3,
    "dup": true
  }
}
```

</details>

#### Call `locations`

`POST /internal/msg/v2/locations`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `users` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (1 to 50 items) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `now` | integer (0 or more) | yes |
| `shares` | list of object (at most 5000 items) | yes |
| `shares[].user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `shares[].key` | string (1 to 200 characters) | yes |
| `shares[].how` | `"standing"`, `"live"`, `"once"` | yes |
| `shares[].since` | integer (0 or more) | yes |
| `shares[].until` | integer (0 or more) | no |
| `away` | list of object (at most 50 items) | no |
| `away[].user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `away[].state` | `"ok"`, `"asked"`, `"recent"`, `"budget"`, `"silent"`, `"denied"`, `"off"`, `"lost"`, `"behind"`, `"lapsed"`, `"gone"`, `"none"` | yes |
| `away[].everyS` | integer (0 or more) | yes |
| `away[].at` | integer (0 or more) | no |
| `away[].platform` | `"ios"`, `"android"` | no |
| `away[].late` | `true` | no |

Cases (2):

- `messaging-host/api-locations-away.json`: Of three people, Ben's closed phone gives his place, and Ana's was never set up
- `messaging-host/api-locations.json`: Who of three people shares where they are: Ana with no end, Ben live for an hour, Cara not at all

<details><summary>Example: `messaging-host/api-locations-away.json`</summary>

```json
{
  "request": {
    "v": 2,
    "users": [
      "emp_Ana-01",
      "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
      "1042"
    ]
  },
  "answer": {
    "v": 2,
    "now": 1764460800000,
    "shares": [],
    "away": [
      {
        "user": "emp_Ana-01",
        "state": "none",
        "everyS": 0
      },
      {
        "user": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
        "state": "denied",
        "everyS": 3600,
        "at": 1764460800000,
        "platform": "ios"
      }
    ]
  }
}
```

</details>

#### Call `locations/stop`

`POST /internal/msg/v2/locations/stop`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `key` | string (1 to 200 characters) | no |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `stopped` | integer (0 or more) | yes |

Cases (1):

- `messaging-host/api-locations-stop.json`: Ben's live share about the order ends before its time

<details><summary>Example: `messaging-host/api-locations-stop.json`</summary>

```json
{
  "request": {
    "v": 2,
    "user": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "key": "order:A-1042:8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f"
  },
  "answer": {
    "v": 2,
    "stopped": 1
  }
}
```

</details>

#### Call `typing`

`POST /internal/msg/v2/typing`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `key` | string (1 to 200 characters) | yes |
| `user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `on` | boolean | yes |

Answer:

Only `v`.

Cases (1):

- `messaging-host/api-typing.json`: The demo's side types

<details><summary>Example: `messaging-host/api-typing.json`</summary>

```json
{
  "request": {
    "v": 2,
    "key": "order:A-1042:-gus_",
    "user": "emp_Ana-01",
    "on": true
  },
  "answer": {
    "v": 2
  }
}
```

</details>

#### Call `messages/remove`

`POST /internal/msg/v2/messages/remove`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `id` | id (1 to 64 of `A-Z a-z 0-9 _ -`) | yes |
| `by` | `"moderation"`, `"retention"`, `"host"` | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `removed` | boolean | yes |

Cases (1):

- `messaging-host/api-messages-remove.json`: A moderator takes a message down: its ciphertext and files go, a tombstone keeps its place

<details><summary>Example: `messaging-host/api-messages-remove.json`</summary>

```json
{
  "request": {
    "v": 2,
    "id": "665000000000000000000d91",
    "by": "moderation"
  },
  "answer": {
    "v": 2,
    "removed": true
  }
}
```

</details>

#### Call `conversations/remove`

`POST /internal/msg/v2/conversations/remove`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `key` | string (1 to 200 characters) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `messages` | integer (0 or more) | yes |

Cases (1):

- `messaging-host/api-conversations-remove.json`: Retention removes a closed conversation

<details><summary>Example: `messaging-host/api-conversations-remove.json`</summary>

```json
{
  "request": {
    "v": 2,
    "key": "order:A-1042:8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f"
  },
  "answer": {
    "v": 2,
    "messages": 12
  }
}
```

</details>

#### Call `conversations/list`

`GET /internal/msg/v2/conversations/list?<fields>`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `since` | integer (0 or more) | no |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `conversations` | list of object (at most 1000 items) | yes |
| `conversations[].key` | string (1 to 200 characters) | yes |
| `conversations[].context` | object or null | yes |
| `conversations[].seq` | integer (0 or more) | yes |
| `conversations[].unread` | integer (0 or more) | yes |
| `conversations[].lastAt` | integer (0 or more) or null | yes |
| `conversations[].last` | object or null | yes |
| `conversations[].last.seq` | integer (1 or more) | yes |
| `conversations[].last.from` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null | yes |
| `conversations[].last.kind` | `"application"`, `"proposal"`, `"commit"`, `"system"` | yes |
| `conversations[].last.at` | integer (0 or more) | yes |
| `conversations[].last.size` | integer (0 or more) | yes |

Cases (1):

- `messaging-host/api-conversations-list.json`: Ana's conversations for the host's own board: metadata only

<details><summary>Example: `messaging-host/api-conversations-list.json`</summary>

```json
{
  "request": {
    "v": 2,
    "user": "emp_Ana-01"
  },
  "answer": {
    "v": 2,
    "conversations": [
      {
        "key": "order:A-1042:8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
        "context": {
          "order": "A-1042"
        },
        "seq": 6,
        "unread": 2,
        "lastAt": 1764460805000,
        "last": {
          "seq": 6,
          "from": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
          "kind": "application",
          "at": 1764460805000,
          "size": 412
        }
      }
    ]
  }
}
```

</details>

#### Call `conversations/state`

`POST /internal/msg/v2/conversations/state`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `keys` | list of string (1 to 200 characters) (1 to 500 items) | yes |
| `user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | no |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `conversations` | list of object (at most 500 items) | yes |
| `conversations[].key` | string (1 to 200 characters) | yes |
| `conversations[].seq` | integer (0 or more) | yes |
| `conversations[].lastAt` | integer (0 or more) or null | yes |
| `conversations[].last` | object or null | yes |
| `conversations[].last.seq` | integer (1 or more) | yes |
| `conversations[].last.from` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null | yes |
| `conversations[].last.kind` | `"application"`, `"proposal"`, `"commit"`, `"system"` | yes |
| `conversations[].last.at` | integer (0 or more) | yes |
| `conversations[].last.size` | integer (0 or more) | yes |
| `conversations[].unread` | integer (0 or more) | no |

Cases (1):

- `messaging-host/api-conversations-state.json`: The host's board: two keys asked at once, the one the service does not hold left out

<details><summary>Example: `messaging-host/api-conversations-state.json`</summary>

```json
{
  "request": {
    "v": 2,
    "keys": [
      "order:A-1042:8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
      "order:A-1043:8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f"
    ],
    "user": "emp_Ana-01"
  },
  "answer": {
    "v": 2,
    "conversations": [
      {
        "key": "order:A-1042:8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
        "seq": 6,
        "lastAt": 1764460805000,
        "last": {
          "seq": 6,
          "from": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
          "kind": "application",
          "at": 1764460805000,
          "size": 412
        },
        "unread": 2
      }
    ]
  }
}
```

</details>

#### Call `unread`

`GET /internal/msg/v2/unread?<fields>`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `conversations` | integer (0 or more) | yes |
| `messages` | integer (0 or more) | yes |

Cases (1):

- `messaging-host/api-unread.json`: Ben's unread counts, for the badge of a push about to be sent

<details><summary>Example: `messaging-host/api-unread.json`</summary>

```json
{
  "request": {
    "v": 2,
    "user": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f"
  },
  "answer": {
    "v": 2,
    "conversations": 2,
    "messages": 3
  }
}
```

</details>

#### Call `reports/evidence`

`GET /internal/msg/v2/reports/evidence?<fields>`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `ref` | id (1 to 64 of `A-Z a-z 0-9 _ -`) | yes |
| `by` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `key` | string (1 to 200 characters) | yes |
| `messages` | list of object (at most 50 items) | yes |
| `messages[].id` | id (1 to 64 of `A-Z a-z 0-9 _ -`) | yes |
| `messages[].seq` | integer (1 or more) | yes |
| `messages[].from` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null | yes |
| `messages[].device` | string (matching `^[A-Za-z0-9_-]{8,64}$`) or null | yes |
| `messages[].at` | integer (0 or more) | yes |
| `messages[].content` | object or null | yes |
| `messages[].content.v` | integer (1 or more) | yes |
| `messages[].content.t` | string (1 to 20 characters) | yes |

Cases (3):

- `messaging-host/api-reports-evidence-other.json`: Another person's report: nothing, as for none
- `messaging-host/api-reports-evidence-types.json`: A report's files as the sender declared them: a type not on the kits' list said as application/octet-stream, a thumbnail that is no picture left out
- `messaging-host/api-reports-evidence.json`: A report's evidence the reporter's device had the service open: the messages as opened, the file without its key, a key that did not fit opening nothing

<details><summary>Example: `messaging-host/api-reports-evidence-other.json`</summary>

```json
{
  "request": {
    "v": 2,
    "ref": "r-80",
    "by": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f"
  },
  "status": 404,
  "answer": {
    "v": 2,
    "code": "not_found"
  }
}
```

</details>

#### Call `reports/remove`

`POST /internal/msg/v2/reports/remove`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `ref` | id (1 to 64 of `A-Z a-z 0-9 _ -`) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `removed` | boolean | yes |

Cases (1):

- `messaging-host/api-reports-remove.json`: The report is gone: its evidence and the files' keys with it

<details><summary>Example: `messaging-host/api-reports-remove.json`</summary>

```json
{
  "request": {
    "v": 2,
    "ref": "r-80"
  },
  "answer": {
    "v": 2,
    "removed": true
  }
}
```

</details>

#### Call `reports/file`

`GET /internal/msg/v2/reports/file?<fields>`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `ref` | id (1 to 64 of `A-Z a-z 0-9 _ -`) | yes |
| `id` | id (1 to 64 of `A-Z a-z 0-9 _ -`) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `data` | string (at most 37748736 characters) | yes |
| `type` | string (1 to 100 characters) | no |

Cases (3):

- `messaging-host/api-reports-file-type.json`: A reported file whose bytes begin as its declared type's do: its type is that one
- `messaging-host/api-reports-file-unchecked.json`: A reported file declared a picture whose bytes are a page: its type is application/octet-stream
- `messaging-host/api-reports-file.json`: A reported file opened whole for the host's admin, with the key the service keeps

<details><summary>Example: `messaging-host/api-reports-file-type.json`</summary>

```json
{
  "request": {
    "v": 2,
    "ref": "r-80",
    "id": "file_71"
  },
  "answer": {
    "v": 2,
    "data": "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==",
    "type": "image/png"
  }
}
```

</details>

#### Call `users/export`

`GET /internal/msg/v2/users/export?<fields>`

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
| `conversations` | list of object | yes |
| `conversations[].key` | string (1 to 200 characters) | yes |
| `conversations[].kind` | `"direct"`, `"group"` | yes |
| `conversations[].context` | object or null | yes |
| `messages` | list of object | yes |
| `messages[].id` | id (1 to 64 of `A-Z a-z 0-9 _ -`) | yes |
| `messages[].conv` | id (1 to 64 of `A-Z a-z 0-9 _ -`) | yes |
| `messages[].seq` | integer (1 or more) | yes |
| `messages[].rev` | integer (0 or more) | yes |
| `messages[].from` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null | yes |
| `messages[].device` | string (matching `^[A-Za-z0-9_-]{8,64}$`) or null | yes |
| `messages[].kind` | `"application"`, `"proposal"`, `"commit"`, `"system"` | yes |
| `messages[].epoch` | integer (0 or more) or null | yes |
| `messages[].body` | string (at most 524288 characters, matching `^[A-Za-z0-9_-]*$`) | yes |
| `messages[].sealed` | string (at most 96000 characters, matching `^[A-Za-z0-9_-]*$`) | no |
| `messages[].size` | integer (0 or more) | yes |
| `messages[].quiet` | boolean | no |
| `messages[].files` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`) (at most 10 items) | no |
| `messages[].commit` | object | no |
| `messages[].commit.adds` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 50 items) | yes |
| `messages[].commit.removes` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 50 items) | yes |
| `messages[].commit.devices` | object | yes |
| `messages[].commit.devices.add` | list of object (at most 100 items) | yes |
| `messages[].commit.devices.add[].user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `messages[].commit.devices.add[].device` | string (matching `^[A-Za-z0-9_-]{8,64}$`) | yes |
| `messages[].commit.devices.drop` | list of object (at most 100 items) | yes |
| `messages[].commit.devices.drop[].user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `messages[].commit.devices.drop[].device` | string (matching `^[A-Za-z0-9_-]{8,64}$`) | yes |
| `messages[].external` | boolean | no |
| `messages[].first` | object | no |
| `messages[].system` | object | no |
| `messages[].system.type` | string (1 to 50 characters) | yes |
| `messages[].system.data` | object | yes |
| `messages[].legacy` | boolean | no |
| `messages[].redactedAt` | integer (0 or more) | no |
| `messages[].until` | integer (0 or more) | no |
| `messages[].for` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (1 to 20 items) | no |
| `messages[].at` | integer (0 or more) | yes |
| `devices` | list of object (at most 100 items) | no |
| `devices[].kind` | `"browser"`, `"app"` | yes |
| `devices[].platform` | `"ios"`, `"android"` or null | yes |
| `devices[].service` | string (1 to 253 characters) or null | yes |
| `devices[].fingerprint` | string (matching `^[0-9a-f]{16}$`) | yes |
| `devices[].lang` | string (matching `^[a-z]{2,3}(-[A-Za-z0-9]{2,8})*$`) or null | yes |
| `devices[].registeredAt` | integer (0 or more) | yes |
| `devices[].seenAt` | integer (0 or more) | yes |
| `groups` | list of object | no |
| `groups[].id` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `groups[].key` | string (1 to 200 characters) | yes |
| `groups[].name` | string (at most 60 characters) | yes |
| `groups[].creator` | boolean | yes |
| `groups[].state` | `"invited"`, `"joined"`, `"declined"`, `"left"`, `"removed"` | yes |
| `groups[].by` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null | yes |
| `groups[].invitedAt` | integer (0 or more) | yes |
| `groups[].joinedAt` | integer (0 or more) or null | yes |
| `groups[].leftAt` | integer (0 or more) or null | yes |
| `groups[].with` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 512 items) | no |
| `groups[].others` | list of object (at most 512 items) | yes |
| `groups[].others[].user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `groups[].others[].state` | `"invited"`, `"joined"`, `"declined"`, `"left"`, `"removed"` | yes |
| `groups[].others[].with` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 512 items) | no |
| `groups[].others[].role` | `"admin"` | no |
| `groups[].others[].quiet` | boolean | no |
| `locations` | list of object | no |
| `locations[].user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `locations[].key` | string (1 to 200 characters) | yes |
| `locations[].how` | `"standing"`, `"live"`, `"once"` | yes |
| `locations[].since` | integer (0 or more) | yes |
| `locations[].until` | integer (0 or more) | no |
| `away` | list of object (at most 3 items) | no |
| `away[].device` | string (matching `^[A-Za-z0-9_-]{8,64}$`) | yes |
| `away[].platform` | `"ios"`, `"android"` | yes |
| `away[].app` | string (at most 40 characters) | yes |
| `away[].state` | `"ok"`, `"asked"`, `"recent"`, `"budget"`, `"silent"`, `"denied"`, `"off"`, `"lost"`, `"behind"`, `"lapsed"`, `"gone"`, `"none"` | yes |
| `away[].since` | integer (0 or more) | yes |
| `away[].seen` | integer (0 or more) | yes |
| `away[].until` | integer (0 or more) | yes |
| `away[].at` | integer (0 or more) | no |

Cases (6):

- `messaging-host/api-users-export-away.json`: Ben's data while his phone gives his place with the app closed
- `messaging-host/api-users-export-companion.json`: A mother's data: the group she is in with her child Dan
- `messaging-host/api-users-export-devices.json`: Ben's data with the devices he registered for message notifications: a browser and an iPhone app, never their push credentials
- `messaging-host/api-users-export-groups.json`: Ben's data with the groups the service keeps: one he is in, one he declined
- `messaging-host/api-users-export-locations.json`: Ana's data while she shares where she is
- `messaging-host/api-users-export.json`: Ben's data: his conversations and entries as the service holds them (sealed: the readable copy is made on his device)

<details><summary>Example: `messaging-host/api-users-export-away.json`</summary>

```json
{
  "request": {
    "v": 2,
    "user": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f"
  },
  "answer": {
    "v": 2,
    "user": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "conversations": [
      {
        "key": "trip:8",
        "kind": "group",
        "context": {
          "trip": "8"
        }
      }
    ],
    "messages": [],
    "devices": [],
    "away": [
      {
        "device": "dF1Xw-xpRLO70VgKJo_Xig",
        "platform": "ios",
        "app": "1.4.0 (12)",
        "state": "ok",
        "since": 1764460800000,
        "seen": 1764460800000,
        "until": 1767052800000
      }
    ]
  }
}
```

</details>

#### Call `users/delete`

`DELETE /internal/msg/v2/users/delete?<fields>`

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
| `deleted.conversations` | integer (0 or more) | yes |
| `deleted.messages` | integer (0 or more) | yes |
| `deleted.devices` | integer (0 or more) | no |
| `deleted.groups` | integer (0 or more) | no |

Cases (3):

- `messaging-host/api-users-delete-devices.json`: Ben's account is deleted: his conversations and lines as before, and the devices he registered for message notifications, counted
- `messaging-host/api-users-delete-groups.json`: Ben's account is deleted: he is taken out of his two groups; the one he made passes to Ana
- `messaging-host/api-users-delete.json`: Ben's account is deleted: his direct conversations whole, his own lines in groups

<details><summary>Example: `messaging-host/api-users-delete-devices.json`</summary>

```json
{
  "request": {
    "v": 2,
    "user": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f"
  },
  "answer": {
    "v": 2,
    "deleted": {
      "conversations": 3,
      "messages": 41,
      "devices": 2
    }
  }
}
```

</details>

#### Call `groups`

`PUT /internal/msg/v2/groups`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `groups` | list of object (1 to 50 items) | yes |
| `groups[].id` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `groups[].name` | string (at most 60 characters) | yes |
| `groups[].creator` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `groups[].members` | list of object (1 to 512 items) | yes |
| `groups[].members[].user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `groups[].members[].state` | `"invited"`, `"joined"`, `"declined"`, `"left"`, `"removed"` | yes |
| `groups[].members[].by` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null | no |
| `groups[].members[].invitedAt` | integer (0 or more) | no |
| `groups[].members[].joinedAt` | integer (0 or more) or null | no |
| `groups[].members[].leftAt` | integer (0 or more) or null | no |
| `groups[].members[].role` | `"admin"` | no |
| `groups[].members[].quiet` | boolean | no |
| `groups[].createdAt` | integer (0 or more) | yes |
| `groups[].rosterRev` | integer (0 or more) | yes |
| `groups[].admins` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 50 items) | no |
| `groups[].invite` | `"admins"`, `"members"` | no |
| `groups[].send` | `"admins"`, `"members"` | no |
| `groups[].count` | integer (0 or more) | no |
| `groups[].companions` | list of object (at most 512 items) | no |
| `groups[].companions[].user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `groups[].companions[].with` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 512 items) | yes |
| `groups[].companions[].along` | boolean | no |
| `groups[].companions[].history` | boolean | no |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `kept` | integer (0 or more) | yes |
| `ignored` | integer (0 or more) | yes |
| `why` | list of object (at most 50 items) | no |
| `why[].id` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `why[].code` | `"same"`, `"older"`, `"too_large"`, `"admins"`, `"busy"` | yes |

Cases (5):

- `messaging-host/api-groups-companions.json`: The host hands Dan's group back: his father comes with him again
- `messaging-host/api-groups-history.json`: The host hands Dan's group back: his father comes with him again, and reads it from the beginning
- `messaging-host/api-groups-ignored-why.json`: The host repeats a group whose answer it lost, and hands back one that changed since: neither is taken, and it is told why
- `messaging-host/api-groups-put-roles.json`: The host hands over a group with its roles and settings: Ben an admin, Cara read-only, only admins ask
- `messaging-host/api-groups.json`: The host hands over the groups it kept: the first is kept, the second the service holds at a later revision already

<details><summary>Example: `messaging-host/api-groups-companions.json`</summary>

```json
{
  "request": {
    "v": 2,
    "groups": [
      {
        "id": "team-8",
        "name": "Swimming",
        "creator": "a",
        "members": [
          {
            "user": "a",
            "state": "joined",
            "by": null,
            "invitedAt": 1764460800000,
            "joinedAt": 1764460800000,
            "leftAt": null
          },
          {
            "user": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
            "state": "joined",
            "by": "a",
            "invitedAt": 1764460800000,
            "joinedAt": 1764460801000,
            "leftAt": null
          },
          {
            "user": "1042",
            "state": "invited",
            "by": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
            "invitedAt": 1764460840000,
            "joinedAt": null,
            "leftAt": null
          }
        ],
        "createdAt": 1764460800000,
        "rosterRev": 1764460840001,
        "companions": [
          {
            "user": "emp_ana-01",
            "with": [
              "a"
            ],
            "along": true,
            "state": "joined",
            "invitedAt": 1764460800000,
            "joinedAt": 1764460800000,
            "leftAt": null
          },
          {
            "user": "-gus_",
            "with": [
              "a"
            ],
            "along": true
          },
          {
            "user": "_cleo-",
            "with": [
              "1042"
            ],
            "along": true,
            "state": "invited",
            "invitedAt": 1764460840000,
            "joinedAt": null,
            "leftAt": null
          }
        ]
      }
    ]
  },
  "answer": {
    "v": 2,
    "kept": 1,
    "ignored": 0
  }
}
```

</details>

#### Call `groups/remove`

`POST /internal/msg/v2/groups/remove`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `group` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `removed` | boolean | yes |
| `messages` | integer (0 or more) | yes |

Cases (1):

- `messaging-host/api-groups-remove.json`: A retention: the group and its conversation of three lines removed whole

<details><summary>Example: `messaging-host/api-groups-remove.json`</summary>

```json
{
  "request": {
    "v": 2,
    "group": "team-7"
  },
  "answer": {
    "v": 2,
    "removed": true,
    "messages": 3
  }
}
```

</details>

#### Call `groups/get`

`GET /internal/msg/v2/groups/get?<fields>`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `id` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `id` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `key` | string (1 to 200 characters) | yes |
| `name` | string (at most 60 characters) | yes |
| `creator` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `members` | list of object (at most 512 items) | yes |
| `members[].user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `members[].state` | `"invited"`, `"joined"`, `"declined"`, `"left"`, `"removed"` | yes |
| `members[].by` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null | yes |
| `members[].invitedAt` | integer (0 or more) | yes |
| `members[].joinedAt` | integer (0 or more) or null | yes |
| `members[].leftAt` | integer (0 or more) or null | yes |
| `members[].role` | `"admin"` | no |
| `members[].quiet` | boolean | no |
| `createdAt` | integer (0 or more) | yes |
| `rosterRev` | integer (0 or more) | yes |
| `admins` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 50 items) | no |
| `invite` | `"admins"`, `"members"` | no |
| `send` | `"admins"`, `"members"` | no |
| `count` | integer (0 or more) | no |
| `companions` | list of object (at most 512 items) | no |
| `companions[].user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `companions[].with` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 512 items) | yes |
| `companions[].along` | boolean | no |
| `companions[].history` | boolean | no |
| `companions[].state` | `"invited"`, `"joined"`, `"removed"` | yes |
| `companions[].invitedAt` | integer (0 or more) | yes |
| `companions[].joinedAt` | integer (0 or more) or null | yes |
| `companions[].leftAt` | integer (0 or more) or null | yes |

Cases (4):

- `messaging-host/api-groups-get-admins.json`: The host reads Ana's group with its roles: Ben an admin, Cara read-only, Dan asked by Ben; only admins ask, everyone sends
- `messaging-host/api-groups-get-companions.json`: The host reads Dan's group: his mother is in with him, his father no more, Cara's mother waits as she does
- `messaging-host/api-groups-get-unknown.json`: A group the service does not keep: not found
- `messaging-host/api-groups-get.json`: The host reads one of the groups the service keeps: its name, who made it, and every row

<details><summary>Example: `messaging-host/api-groups-get-admins.json`</summary>

```json
{
  "request": {
    "v": 2,
    "id": "team-7"
  },
  "answer": {
    "v": 2,
    "id": "team-7",
    "key": "group:team-7",
    "name": "Order A-1042",
    "creator": "emp_Ana-01",
    "members": [
      {
        "user": "emp_Ana-01",
        "state": "joined",
        "by": null,
        "invitedAt": 1764460800000,
        "joinedAt": 1764460800000,
        "leftAt": null
      },
      {
        "user": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
        "state": "joined",
        "by": "emp_Ana-01",
        "invitedAt": 1764460800000,
        "joinedAt": 1764460801000,
        "leftAt": null,
        "role": "admin"
      },
      {
        "user": "1042",
        "state": "joined",
        "by": "emp_Ana-01",
        "invitedAt": 1764460800000,
        "joinedAt": 1764460802000,
        "leftAt": null,
        "quiet": true
      },
      {
        "user": "a",
        "state": "invited",
        "by": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
        "invitedAt": 1764460840000,
        "joinedAt": null,
        "leftAt": null
      }
    ],
    "createdAt": 1764460800000,
    "rosterRev": 1764460840000,
    "admins": [
      "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f"
    ],
    "invite": "admins",
    "send": "members",
    "count": 4
  }
}
```

</details>

#### Call `groups/of`

`POST /internal/msg/v2/groups/of`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `users` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (1 to 100 items) | yes |
| `states` | list of `"invited"`, `"joined"`, `"declined"`, `"left"`, `"removed"` (1 to 5 items) | no |
| `after` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | no |
| `limit` | integer (1 to 100) | no |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `groups` | list of object (at most 100 items) | yes |
| `groups[].id` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `groups[].key` | string (1 to 200 characters) | yes |
| `groups[].name` | string (at most 60 characters) | yes |
| `groups[].creator` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `groups[].members` | list of object (at most 512 items) | yes |
| `groups[].members[].user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `groups[].members[].state` | `"invited"`, `"joined"`, `"declined"`, `"left"`, `"removed"` | yes |
| `groups[].members[].by` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null | yes |
| `groups[].members[].invitedAt` | integer (0 or more) | yes |
| `groups[].members[].joinedAt` | integer (0 or more) or null | yes |
| `groups[].members[].leftAt` | integer (0 or more) or null | yes |
| `groups[].members[].role` | `"admin"` | no |
| `groups[].members[].quiet` | boolean | no |
| `groups[].createdAt` | integer (0 or more) | yes |
| `groups[].rosterRev` | integer (0 or more) | yes |
| `groups[].admins` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 50 items) | no |
| `groups[].invite` | `"admins"`, `"members"` | no |
| `groups[].send` | `"admins"`, `"members"` | no |
| `groups[].count` | integer (0 or more) | no |
| `groups[].companions` | list of object (at most 512 items) | no |
| `groups[].companions[].user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `groups[].companions[].with` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 512 items) | yes |
| `groups[].companions[].along` | boolean | no |
| `groups[].companions[].history` | boolean | no |
| `groups[].companions[].state` | `"invited"`, `"joined"`, `"removed"` | yes |
| `groups[].companions[].invitedAt` | integer (0 or more) | yes |
| `groups[].companions[].joinedAt` | integer (0 or more) or null | yes |
| `groups[].companions[].leftAt` | integer (0 or more) or null | yes |
| `next` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | no |

Cases (2):

- `messaging-host/api-groups-of-next.json`: The page after it: Cara's group Ben is in, the last
- `messaging-host/api-groups-of.json`: The groups Ana or Ben are in, a page of one: Ana's, then `next` for the page after it

<details><summary>Example: `messaging-host/api-groups-of-next.json`</summary>

```json
{
  "request": {
    "v": 2,
    "users": [
      "emp_Ana-01",
      "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f"
    ],
    "states": [
      "joined",
      "left"
    ],
    "after": "team-7",
    "limit": 1
  },
  "answer": {
    "v": 2,
    "groups": [
      {
        "id": "team-8",
        "key": "group:team-8",
        "name": "Order A-1043",
        "creator": "1042",
        "members": [
          {
            "user": "1042",
            "state": "joined",
            "by": null,
            "invitedAt": 1764460860000,
            "joinedAt": 1764460860000,
            "leftAt": null
          },
          {
            "user": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
            "state": "joined",
            "by": "1042",
            "invitedAt": 1764460860000,
            "joinedAt": 1764460861000,
            "leftAt": null
          }
        ],
        "createdAt": 1764460860000,
        "rosterRev": 1764460861000
      }
    ]
  }
}
```

</details>

#### Call `admin/messaging`

`GET /internal/msg/v2/admin/messaging?<fields>`

Request:

Only `v`.

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `days` | list of object (at most 400 items) | yes |
| `days[].day` | string (matching `^\d{4}-\d{2}-\d{2}$`) | yes |
| `days[].messages` | integer (0 or more) | yes |
| `days[].conversations` | integer (0 or more) | yes |
| `days[].senders` | integer (0 or more) | yes |

Cases (1):

- `messaging-host/api-admin-messaging.json`: The admin's page: counts by day, no words

<details><summary>Example: `messaging-host/api-admin-messaging.json`</summary>

```json
{
  "request": {
    "v": 2
  },
  "answer": {
    "v": 2,
    "days": [
      {
        "day": "2025-11-30",
        "messages": 46,
        "conversations": 8,
        "senders": 9
      }
    ]
  }
}
```

</details>

#### Call `alerts/devices`

`PUT /internal/msg/v2/alerts/devices`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `devices` | list of object (1 to 100 items) | yes |
| `devices[].user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `devices[].web` | object | no |
| `devices[].web.endpoint` | string (1 to 1024 characters) | yes |
| `devices[].web.keys` | object | yes |
| `devices[].web.keys.p256dh` | string (80 to 100 characters, matching `^[A-Za-z0-9_-]+=*$`) | yes |
| `devices[].web.keys.auth` | string (16 to 32 characters, matching `^[A-Za-z0-9_-]+=*$`) | yes |
| `devices[].phone` | object | no |
| `devices[].phone.token` | string (32 to 4096 characters, matching `^[A-Za-z0-9_:-]+$`) | yes |
| `devices[].phone.platform` | `"ios"`, `"android"` | yes |
| `devices[].lang` | string (matching `^[a-z]{2,3}(-[A-Za-z0-9]{2,8})*$`) | no |
| `devices[].sid` | string (1 to 200 characters) | no |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `kept` | integer (0 or more) | yes |

Cases (1):

- `messaging-host/api-alerts-devices.json`: Acme hands the service the browsers and phones its people registered before the service sent message notifications

<details><summary>Example: `messaging-host/api-alerts-devices.json`</summary>

```json
{
  "request": {
    "v": 2,
    "devices": [
      {
        "user": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
        "web": {
          "endpoint": "https://fcm.googleapis.com/fcm/send/ben-chrome-fixture",
          "keys": {
            "p256dh": "BNcRdreALRFXTkOOUHK1EtK2wtaz5Ry4YfYCA_0QTpQtUbVlUls0VJXg7A8u-Ts1XbjhazAkj7I99e8QcYP7DkM",
            "auth": "tBHItJI5svbpez7KI4CCXg"
          }
        },
        "lang": "nl",
        "sid": "ben-session-fixture"
      },
      {
        "user": "emp_Ana-01",
        "phone": {
          "token": "ana-iphone-fcm-token-fixture:APA91bFixture",
          "platform": "ios"
        },
        "lang": "de"
      }
    ]
  },
  "answer": {
    "v": 2,
    "kept": 2
  }
}
```

</details>

#### Call `status`

`GET /internal/msg/v2/status?<fields>`

Request:

Only `v`.

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `ok` | boolean | yes |
| `mode` | `"embedded"`, `"standalone"` | yes |
| `storage` | `"up"`, `"down"`, `"unknown"` | yes |
| `messaging` | object | no |
| `messaging.filesDoor` | string (at most 300 characters) or null | yes |
| `interfaces` | object | no |
| `interfaces.msg` | object | no |
| `interfaces.msg.version` | string (1 to 20 characters) | yes |
| `interfaces.msg.calls` | list of string (1 to 60 characters) (at most 100 items) | yes |
| `interfaces.keys` | object | no |
| `interfaces.keys.version` | string (1 to 20 characters) | yes |
| `interfaces.keys.calls` | list of string (1 to 60 characters) (at most 100 items) | yes |
| `interfaces.calls` | object | no |
| `interfaces.calls.version` | string (1 to 20 characters) | yes |
| `interfaces.calls.calls` | list of string (1 to 60 characters) (at most 100 items) | yes |

Cases (14):

- `messaging-host/api-status-interfaces-2-1.json`: The service tells its host API's version, 2.1, and every call it knows
- `messaging-host/api-status-interfaces-2-10.json`: The service tells its host API's version, 2.10
- `messaging-host/api-status-interfaces-2-11.json`: The service tells its host API's version, 2.11
- `messaging-host/api-status-interfaces-2-12.json`: The service tells its host API's version, 2.12
- `messaging-host/api-status-interfaces-2-13.json`: The service tells its host API's version, 2.13
- `messaging-host/api-status-interfaces-2-2.json`: The service tells its host API's version, 2.2, and every call it knows
- `messaging-host/api-status-interfaces-2-4.json`: The service tells its host API's version, 2.4, and every call it knows
- `messaging-host/api-status-interfaces-2-5.json`: The service tells its host API's version, 2.5, and every call it knows
- `messaging-host/api-status-interfaces-2-6.json`: The service tells its host API's version, 2.6, and every call it knows
- `messaging-host/api-status-interfaces-2-7.json`: The service tells its host API's version, 2.7, and every call it knows
- `messaging-host/api-status-interfaces-2-8.json`: The service tells its host API's version, 2.8, and the address the tenant's pages send and read files at
- `messaging-host/api-status-interfaces-2-9.json`: The service tells its host API's version, 2.9, with the two calls about locations
- `messaging-host/api-status-interfaces.json`: The service tells its host API's version and every call it knows
- `messaging-host/api-status.json`: The service's light: the service answers, its files' bucket too

<details><summary>Example: `messaging-host/api-status-interfaces-2-1.json`</summary>

```json
{
  "request": {
    "v": 2
  },
  "answer": {
    "v": 2,
    "ok": true,
    "mode": "embedded",
    "storage": "up",
    "interfaces": {
      "msg": {
        "version": "2.1",
        "calls": [
          "conversations",
          "pairs/revoke",
          "messages",
          "typing",
          "messages/remove",
          "conversations/remove",
          "conversations/list",
          "conversations/state",
          "unread",
          "reports/evidence",
          "reports/remove",
          "reports/file",
          "users/export",
          "users/delete",
          "admin/messaging",
          "alerts/devices",
          "status"
        ]
      }
    }
  }
}
```

</details>

### Events

| Name | Type | Since |
| :--- | :--- | :--- |
| [`message.posted`](#event-messageposted) | event | 2.0 |
| [`message.changed`](#event-messagechanged) | event | 2.0 |
| [`conversation.read`](#event-conversationread) | event | 2.0 |
| [`conversation.unread`](#event-conversationunread) | event | 2.3 |
| [`conversation.refused`](#event-conversationrefused) | event | 2.0 |
| [`locations.away`](#event-locationsaway) | event | 2.10 |
| [`group.changed`](#event-groupchanged) | event | 2.4 |

#### Event `message.posted`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `conv` | id (1 to 64 of `A-Z a-z 0-9 _ -`) | yes |
| `key` | string (1 to 200 characters) | yes |
| `kind` | `"direct"`, `"group"` | yes |
| `context` | object or null | yes |
| `to` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 50 items) | yes |
| `toCount` | integer (0 or more) | no |
| `first` | boolean | no |
| `message` | object | yes |
| `message.id` | id (1 to 64 of `A-Z a-z 0-9 _ -`) | yes |
| `message.seq` | integer (1 or more) | yes |
| `message.from` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null | yes |
| `message.device` | string (matching `^[A-Za-z0-9_-]{8,64}$`) or null | yes |
| `message.kind` | `"application"`, `"proposal"`, `"commit"`, `"system"` | yes |
| `message.at` | integer (0 or more) | yes |
| `message.size` | integer (0 or more) | yes |
| `message.files` | integer (0 or more) | yes |

Cases (2):

- `messaging-host/event-message-posted.json`: Ana wrote to Ben: the host decides the alerts (push, browser notification, unread e-mail) from this alone
- `messaging-host/event-message-to-many.json`: Ana wrote in her year group of 256: `to` is empty, `toCount` says 255 may read it

<details><summary>Example: `messaging-host/event-message-posted.json`</summary>

```json
{
  "v": 2,
  "id": "1764460860000-0",
  "tenant": "acme",
  "type": "message.posted",
  "at": 1764460860000,
  "data": {
    "conv": "665000000000000000000c90",
    "key": "order:A-1042:8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "kind": "direct",
    "context": {
      "order": "A-1042"
    },
    "to": [
      "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f"
    ],
    "first": true,
    "message": {
      "id": "665000000000000000000d93",
      "seq": 2,
      "from": "emp_Ana-01",
      "device": "ana-laptop-01",
      "kind": "application",
      "at": 1764460860000,
      "size": 96,
      "files": 0
    }
  }
}
```

</details>

#### Event `message.changed`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `conv` | id (1 to 64 of `A-Z a-z 0-9 _ -`) | yes |
| `key` | string (1 to 200 characters) | yes |
| `id` | id (1 to 64 of `A-Z a-z 0-9 _ -`) | yes |
| `change` | `"redacted"` | yes |

Cases (1):

- `messaging-host/event-message-changed.json`: A message was redacted by its author

<details><summary>Example: `messaging-host/event-message-changed.json`</summary>

```json
{
  "v": 2,
  "id": "1764460860000-0",
  "tenant": "acme",
  "type": "message.changed",
  "at": 1764460860000,
  "data": {
    "conv": "665000000000000000000c90",
    "key": "order:A-1042:8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "id": "665000000000000000000d93",
    "change": "redacted"
  }
}
```

</details>

#### Event `conversation.read`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `conv` | id (1 to 64 of `A-Z a-z 0-9 _ -`) | yes |
| `key` | string (1 to 200 characters) | yes |
| `user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `seq` | integer (0 or more) | yes |

Cases (1):

- `messaging-host/event-conversation-read.json`: Ben read up to the newest: the host takes its alerts back

<details><summary>Example: `messaging-host/event-conversation-read.json`</summary>

```json
{
  "v": 2,
  "id": "1764460860000-0",
  "tenant": "acme",
  "type": "conversation.read",
  "at": 1764460860000,
  "data": {
    "conv": "665000000000000000000c90",
    "key": "order:A-1042:8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "user": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "seq": 2
  }
}
```

</details>

#### Event `conversation.unread`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `conv` | id (1 to 64 of `A-Z a-z 0-9 _ -`) | yes |
| `key` | string (1 to 200 characters) | yes |
| `kind` | `"direct"`, `"group"` | yes |
| `context` | object or null | yes |
| `user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `from` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null | yes |
| `since` | integer (0 or more) | yes |
| `unread` | integer (1 or more) | yes |

Cases (1):

- `messaging-host/event-conversation-unread.json`: Ben has not read Ana's message an hour after it came: the host sends its reminder

<details><summary>Example: `messaging-host/event-conversation-unread.json`</summary>

```json
{
  "v": 2,
  "id": "1764460860000-0",
  "tenant": "acme",
  "type": "conversation.unread",
  "at": 1764464460000,
  "data": {
    "conv": "665000000000000000000c90",
    "key": "order:A-1042:8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "kind": "direct",
    "context": {
      "order": "A-1042"
    },
    "user": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "from": "emp_Ana-01",
    "since": 1764460860000,
    "unread": 1
  }
}
```

</details>

#### Event `conversation.refused`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `key` | string (1 to 200 characters) | yes |
| `from` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |

Cases (1):

- `messaging-host/event-conversation-refused.json`: Dan was refused a conversation (a counter)

<details><summary>Example: `messaging-host/event-conversation-refused.json`</summary>

```json
{
  "v": 2,
  "id": "1764460860000-0",
  "tenant": "acme",
  "type": "conversation.refused",
  "at": 1764460860000,
  "data": {
    "key": "order:A-1042:8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "from": "a"
  }
}
```

</details>

#### Event `locations.away`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `state` | `"ok"`, `"asked"`, `"recent"`, `"budget"`, `"silent"`, `"denied"`, `"off"`, `"lost"`, `"behind"`, `"lapsed"`, `"gone"`, `"none"` | yes |

Cases (1):

- `messaging-host/event-locations-away.json`: Ben's closed phone no longer gives his place: its location permission is gone

<details><summary>Example: `messaging-host/event-locations-away.json`</summary>

```json
{
  "v": 2,
  "id": "1764460860000-0",
  "tenant": "acme",
  "type": "locations.away",
  "at": 1764460860000,
  "data": {
    "user": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
    "state": "denied"
  }
}
```

</details>

#### Event `group.changed`

`data`:

| Field | Type | Required |
| :--- | :--- | :--- |
| `group` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `key` | string (1 to 200 characters) | yes |
| `name` | string (at most 60 characters) | yes |
| `action` | `"created"`, `"invited"`, `"joined"`, `"declined"`, `"left"`, `"removed"`, `"deleted"`, `"role"`, `"set"`, `"quiet"` | yes |
| `by` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) or null | yes |
| `user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | no |
| `added` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (1 to 19 items) | no |
| `members` | list of object (at most 50 items) | yes |
| `members[].user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `members[].state` | `"invited"`, `"joined"`, `"declined"`, `"left"`, `"removed"` | yes |
| `members[].role` | `"admin"` | no |
| `members[].quiet` | boolean | no |
| `count` | integer (0 or more) | no |
| `companions` | list of object (at most 50 items) | no |
| `companions[].user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `companions[].with` | list of id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) (at most 50 items) | yes |
| `companions[].state` | `"invited"`, `"joined"` | yes |
| `ended` | `true` | no |

Cases (5):

- `messaging-host/event-group-changed-companions.json`: Cara accepted: her mother is in with her
- `messaging-host/event-group-changed-ended.json`: Ana's account was deleted and nobody else was in her group: it went, with its conversation
- `messaging-host/event-group-changed-large.json`: A pupil joined the year group of 120: `members` is empty and `count` says 120
- `messaging-host/event-group-changed-role.json`: Ana made Ben an admin of her group
- `messaging-host/event-group-changed.json`: Ana asked Dan into the group: the host may send its own notification of the invitation

<details><summary>Example: `messaging-host/event-group-changed-companions.json`</summary>

```json
{
  "v": 2,
  "id": "1764460860000-1",
  "tenant": "acme",
  "type": "group.changed",
  "at": 1764460900000,
  "data": {
    "group": "team-8",
    "key": "group:team-8",
    "name": "Swimming",
    "action": "joined",
    "by": "1042",
    "user": "1042",
    "members": [
      {
        "user": "a",
        "state": "joined"
      },
      {
        "user": "8f14e45f-ea8e-4c3b-9d2f-1c2b3a4d5e6f",
        "state": "joined"
      },
      {
        "user": "1042",
        "state": "joined"
      }
    ],
    "count": 5,
    "companions": [
      {
        "user": "emp_ana-01",
        "with": [
          "a"
        ],
        "state": "joined"
      },
      {
        "user": "_cleo-",
        "with": [
          "1042"
        ],
        "state": "joined"
      }
    ]
  }
}
```

</details>
<!-- end generated -->
