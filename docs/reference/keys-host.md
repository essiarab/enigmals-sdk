# The key directory's host interface

The key directory keeps each person's public keys, their list of devices and their encrypted backup
(their "vault"). It never holds a key that opens anything. Your server asks it four things, each
after your own checks, because who a person is belongs to your app:

- `identity/reset`: allow a person a new account key (they lost every device and their backup).
  Ask it only after you re-checked their sign-in; their devices then set up again.
- `devices/suspend`: sign one device of a person out from afar, or all of them (a session an
  administrator ended, an account suspended): they leave every group. Ask it beside the calls'
  `sessions/end` and `users/shut`. **This deletes what the device holds, for good**: its messages, its
  keys and its place among the person's devices go as its page or app opens the next time, with a new
  sign-in (the engine does it at its start) or without one (where your page calls `forgetSignedOut`,
  from 0.24.2). Whoever signs in there again begins as on a new device, and needs another device or
  their backup for the older messages. So do not ask it for a session that only ran out, nor for a
  person who signed in again since: it would be their device of now.
- `users/export` and `users/delete`: a person's entry, for their data export and their account's
  deletion.

`<method> <the service>/internal/keys/v2/<name>`, with the calls' admin token
([call-host.md](call-host.md#tokens)) in `Authorization: Bearer`; a `GET` carries its fields in the
query string, the others as a JSON body. A refusal is an HTTP status with
`{ "v": 2, "code": "<code>" }`. This is keys-2: every message says `v: 2`, and a person is named by
your own id (1 to 64 of `A-Z a-z 0-9 _ -`). The code is `@essiarab/enigmals-host/keys/contract`
(`checkApi(name, 'request', value)` checks a request before you send it). Its client is
`createApiClient({ url, token })` of `@essiarab/enigmals-host/keys/client` (from 0.16.0): a `GET` in
the query, any other method a JSON body, the request checked against keys-2 before it goes, a
refusal rejected with its `code` and `status`, a service not reached with `unavailable`.

What a device says to the directory (its keys, its list, its vault, linking a new device) is in the
[messaging protocol](messaging-protocol.md#the-key-directory).

## A device that was signed out, with nobody signed in

From 0.24.2 your page or app can ask, before anybody signs in, whether a device it holds was signed out
from afar or its account deleted, and then delete what it holds:

```js
import { forgetSignedOut, forgetDevice } from '@essiarab/enigmals-web/keys/engine/store/forget.js';

const looked = await forgetSignedOut({ tenant, url, native, signedIn: () => whoIsSignedIn() });
// [{ user, state, forgotten }]
```

- It is for a page where **nobody is signed in**. `signedIn` is your own word on who is, if anybody (the id
  or null, or a promise of it): it is asked right before each device would be wiped, that person's is never
  touched, and nothing is wiped where it fails. Everybody whose engine runs in any tab is left alone too.
  Always give it: somebody may sign in while the service is asked.
- `state`: `signed-out` and `closed` (the account was deleted) were wiped; `listed`, `replaced` (the person
  began again with new keys elsewhere), `unknown`, `signed-in` and `unreachable` were not.
- A device wipes itself only on a word that is newer than what it knows of itself. A directory restored from
  a backup therefore wipes nobody; devices signed out before the service was 0.24.2 are `unknown`.
- `forgetDevice({ tenant, user, native, signedIn })` wipes at once, for when your own server said so.

## Every call

Made from the contract; see [how](README.md#how-these-documents-are-made).

<!-- generated: keys-host -->
| Name | Where | Since |
| :--- | :--- | :--- |
| [`identity/reset`](#call-identityreset) | POST /internal/keys/v2/identity/reset | not in a fixture |
| [`users/delete`](#call-usersdelete) | DELETE /internal/keys/v2/users/delete | not in a fixture |
| [`users/export`](#call-usersexport) | GET /internal/keys/v2/users/export?<fields> | not in a fixture |
| [`devices/suspend`](#call-devicessuspend) | POST /internal/keys/v2/devices/suspend | not in a fixture |

#### Call `identity/reset`

`POST /internal/keys/v2/identity/reset`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `gen` | integer (1 or more) | yes |

#### Call `users/delete`

`DELETE /internal/keys/v2/users/delete`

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
| `deleted.devices` | integer (0 or more) | yes |
| `deleted.vault` | integer (0 or more) | yes |

#### Call `users/export`

`GET /internal/keys/v2/users/export?<fields>`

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
| `ak` | string (matching `^[A-Za-z0-9_-]{122}$`) or null | yes |
| `gen` | integer (0 or more) | yes |
| `list` | object or null | yes |
| `list.v` | `1` | yes |
| `list.user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `list.gen` | integer (1 or more) | yes |
| `list.rev` | integer (1 or more) | yes |
| `list.prev` | `""` or string (matching `^[A-Za-z0-9_-]{43}$`) | yes |
| `list.at` | integer (0 or more) | yes |
| `list.devices` | list of object (1 to 20 items) | yes |
| `list.devices[].v` | `1` | yes |
| `list.devices[].user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `list.devices[].device` | string (matching `^[A-Za-z0-9_-]{22}$`) | yes |
| `list.devices[].kind` | `"full"`, `"call"` | yes |
| `list.devices[].key` | string (matching `^[A-Za-z0-9_-]{122}$`) | yes |
| `list.devices[].addedAt` | integer (0 or more) | yes |
| `list.devices[].sig` | string (80 to 120 characters, matching `^[A-Za-z0-9_-]+$`) | yes |
| `list.devices[].mls` | object | no |
| `list.devices[].mls.key` | string (43 to 2800 characters, matching `^[A-Za-z0-9_-]+$`) | yes |
| `list.devices[].mls.sig` | string (80 to 120 characters, matching `^[A-Za-z0-9_-]+$`) | yes |
| `list.devices[].guests` | object | no |
| `list.devices[].guests.until` | integer (0 or more) | yes |
| `list.devices[].guests.sig` | string (80 to 120 characters, matching `^[A-Za-z0-9_-]+$`) | yes |
| `list.lost` | list of string (matching `^[A-Za-z0-9_-]{22}$`) (at most 50 items) | yes |
| `list.sig` | string (80 to 120 characters, matching `^[A-Za-z0-9_-]+$`) | yes |
| `log` | list of object (at most 10000 items) | yes |
| `log[].gen` | integer (1 or more) | yes |
| `log[].rev` | integer (1 or more) | yes |
| `log[].hash` | string (matching `^[A-Za-z0-9_-]{43}$`) | yes |
| `log[].at` | integer (0 or more) | yes |
| `was` | list of object | no |
| `was[].ak` | string (matching `^[A-Za-z0-9_-]{122}$`) | yes |
| `was[].gen` | integer (1 or more) | yes |
| `was[].cert` | object | yes |
| `was[].cert.v` | `1` | yes |
| `was[].cert.user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `was[].cert.device` | string (matching `^[A-Za-z0-9_-]{22}$`) | yes |
| `was[].cert.kind` | `"full"`, `"call"` | yes |
| `was[].cert.key` | string (matching `^[A-Za-z0-9_-]{122}$`) | yes |
| `was[].cert.addedAt` | integer (0 or more) | yes |
| `was[].cert.sig` | string (80 to 120 characters, matching `^[A-Za-z0-9_-]+$`) | yes |
| `was[].cert.mls` | object | no |
| `was[].cert.mls.key` | string (43 to 2800 characters, matching `^[A-Za-z0-9_-]+$`) | yes |
| `was[].cert.mls.sig` | string (80 to 120 characters, matching `^[A-Za-z0-9_-]+$`) | yes |
| `was[].cert.guests` | object | no |
| `was[].cert.guests.until` | integer (0 or more) | yes |
| `was[].cert.guests.sig` | string (80 to 120 characters, matching `^[A-Za-z0-9_-]+$`) | yes |
| `was[].mls` | list of object (at most 4 items) | yes |
| `was[].mls[].key` | string (43 to 2800 characters, matching `^[A-Za-z0-9_-]+$`) | yes |
| `was[].mls[].sig` | string (80 to 120 characters, matching `^[A-Za-z0-9_-]+$`) | yes |
| `was[].at` | integer (0 or more) | yes |

#### Call `devices/suspend`

`POST /internal/keys/v2/devices/suspend`

Request:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `user` | id (1 to 64 of `A-Z a-z 0-9 _ -`, not starting `guest_`) | yes |
| `device` | string (matching `^[A-Za-z0-9_-]{22}$`) | no |

Answer:

| Field | Type | Required |
| :--- | :--- | :--- |
| `v` | `2` | yes |
| `suspended` | integer (0 or more) | yes |
<!-- end generated -->
