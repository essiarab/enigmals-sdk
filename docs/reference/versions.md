# Versions and deprecation

What has a version in EnigmaLS, what may change inside a version, and how something is retired.

## What has a version

**A release** carries one version, `MAJOR.MINOR.PATCH` (semantic versioning), for everything it
publishes: the npm packages `@essiarab/enigmals-web` and `@essiarab/enigmals-host`, the service's
image `enigmals-service`, the Android kit's Maven artifacts `com.essiarab.enigmals:*` and the iPhone
kit's Swift package (the release's git tag `v<version>`). Take every part at the same version
(the Android kit at its minor's, x.y.0, beside a patch release: Maven Central has the minor releases alone).
[CHANGELOG.md](../../CHANGELOG.md) lists each release.

**A contract** has a version of its own, apart from the release:

| Contract | How the version is told |
| :--- | :--- |
| The calls' host interface | `v: 2` on every message, at the `v2` paths; the minor version (2.0, 2.1, 2.2, ...) in the host kit's `calls/contract` (`INTERFACE`) and in the messaging host API's `status` (`interfaces`) |
| Messaging's host interface | `v: 2` on every message, at the `v2` paths; `INTERFACE` and `INTERFACES` (the versions served) in `messaging/contract`, and `status` |
| The key directory's host interface | `keys-2`; `v: 2` on every message, at the `v2` path |
| The call, messaging and key directory protocols | one number for the three, `PROTOCOL` 2: a browser's and a guest's socket say it beside their credential (`auth: { token, v: 2 }`), a phone's session request in its `v`, a phone app when it pairs (`calls`) |

The table in the [reference's index](README.md) gives today's versions.

**Release 0.10.0 serves version 2 alone**: call, messaging and key directory protocol 2, the calls'
and messaging's host interfaces 2.0, and `keys-2`. Version 1 of each (call, messaging and key
directory protocol 1; host interfaces 1.6, 1.4 and keys-1) ended with that release: a socket that
does not say `v: 2` is refused with the code `protocol`, a phone's session below 2 is answered 426,
and a host is asked and answered at the `v2` paths only. Version 1's documents are kept, as they
were, with the service's design. **Release 0.12.0** adds the calls' and messaging's host interfaces
2.1 (presence and a host's notices to many people): additions only, so a host of 2.0 is served as
before. **Release 0.13.0** adds the calls' host interface 2.2 (pair rooms, and the host API's
`calls/of`); messaging's stays 2.1. A host of 2.0 or 2.1 is served as before: 2.2's pair question
reaches a host only once the operator has switched pair rooms on for its tenant (below). **Release
0.15.0** adds the calls' host interface 2.3 (`push/send`: the service delivers a host's own
notifications; a ring's notification when `authorize` says `ringPush`) and messaging's host
interface 2.2: a person's devices of the message notifications in `users/export` (`devices`) and
their count in `users/delete` (`deleted.devices`), two optional answer fields a host of 2.0 or 2.1
reads past. **Release 0.17.0** adds three events to messaging protocol 2 (`msg:extras`, `msg:gifs`,
`msg:preview`: the chat extras); a client that does not send them is told nothing, and the host
interfaces stay as they were. **Release 0.19.0** adds the calls' host interface 2.4 (a person's
recent calls, a two-person call's kept lines, the tenant's call settings, the presence choice kept
by the service) and messaging's 2.3 and 2.4 (the event `conversation.unread`; the groups the service
keeps, with the optional callback `group`), `presence:choose` to call protocol 2 and the `grp:*`
events to messaging protocol 2. **Release 0.20.0** adds the calls' host interface 2.5 (the phones
the service keeps, quiet hours for notifications, a block that closes rooms) and messaging's 2.5 (a
reported file's checked type, `notify`'s `hold`, a host's read of its groups), and `phone:pair`,
`phone:people-token`, `phone:checks`, `quiet:get` and `quiet:set` to call protocol 2. **Release 0.24.0**
adds messaging's host interface 2.7: a roster's member may be `quiet`, one who reads along and whose
read position nobody else is told. **Release 0.24.3** adds the calls' host interface 2.8 (`unsaid` in the
`presence` answer) and `id:past` to the key directory's protocol 2. **Release 0.25.0** adds
messaging's host interface 2.8 (`messaging.filesDoor` in the `status` answer) and, to messaging
protocol 2, the event `conv:gone` and `total` in the answer of `msg:sync`. **Release 0.26.0** adds messaging's host interface 2.9 (a roster's
`locate`, `locations`, `locations/stop`, `users/export`'s `locations`) and, to messaging protocol 2, `loc:share`,
`loc:put`, `loc:stop`, `loc:get`, `loc:mine`, `loc:at`, `loc:gone`, `loc:wanted` and `mine.locate`. **Release 0.27.0** adds
messaging's host interface 2.10 (a roster's `away` and `rouse`, `away` in `locations` and `users/export`, the event
`locations.away`) and, to messaging protocol 2, `loc:away:set`, `loc:away:off`, `loc:base`, `loc:base-wanted`,
`mine.away`, `mine.rouse`, a place's `by`, and `away` in the answers of `loc:get` and `loc:mine`. **Release 0.28.0** adds the calls' host interface 2.9 (the call token's
`calls: false`) and, to call protocol 2, the refusal `calls_held`. **Release 0.35.0** adds `log` in the answer of `id:hello`, and `id:log`,
`id:log:proof`, `id:log:own`, `id:log:grew` and `id:log:points`, to the key directory's protocol 2. All of it is additive: a host of an earlier 2.x is served as before.

## Inside a version: only additions

A contract's major version (the `v` of its messages) never breaks a reader. Inside it, a minor
version may only add:

- an optional field, in a request, an answer or an event;
- a new event type;
- a new optional callback (the service asks it only of a host that serves it; a host that does not
  answers 404, and the service takes that as none);
- a new host API call;
- a new value of an enum, only where every older receiver is unaffected: a value the host sends and
  the service takes (an older host never sends it, so it sees nothing change), such as
  `rooms/recap`'s `queued` (added in version 1.6). A new value in what the service sends a host (an answer, an
  event, a callback's request) is not minor: an older host may refuse it, or read it as something
  else. A new value the host may send asks the host to check the service's version first (`status`).
  So 2.2's pair room, which asks the `room` callback with `kind: 'pair'` (a value a host of 2.0 or
  2.1 never saw, and might allow by person alone), is asked of a host only once the service's
  operator has switched pair rooms on for its tenant (`registry rooms <tenant> pair on`); until then
  an entry is refused `not_enabled` and the host is not asked. A host of 2.2 refuses a `kind` it
  does not know.

It never removes or renames a field, makes an optional field required, changes a field's type or
meaning, or adds a callback a host must answer. What that needs is a new major version.

**What that asks of you:**

- Read loosely. Every object of every contract is loose: keep and ignore a field you do not know,
  in a request, an answer or an event. A newer service may send fields you have never seen; a
  host that refuses them breaks at the next release. [The host check](host-check.md) tries this.
- Ignore an event type you do not know (acknowledge it and move on).
- Answer only with the fields the contract has. The service ignores extra fields in most answers,
  but a refusal is exactly its fields (for example `converse`'s `{ "v": 2, "allow": false }`).
- Before you call a host API call that came in a later minor version, read `status`: a call the
  service does not list is one it does not know yet; try again after its upgrade.

**Each minor version's cases are new fixtures.** A case is never rewritten: a version's cases stay
what a host of that version must answer, and the next version's are new files, each naming its
version in `hostInterface` (`"2.0"` for version 2.0's cases, `"2.1"` and on for those each later one added, all under
`contracts/fixtures/v2/`). The host check takes the version your door speaks (`--interface`).

## A new major version

A change that is not an addition is a new major version of that contract (host interface 3,
protocol 3). It is written as a document of its own, with its own fixtures, and **the service serves
it beside the old one**: each connection says the version it speaks (a socket's `v`, a phone's
session request), each tenant moves when its server and its apps are ready, and nothing moves a
tenant for it. A kit that is refused because its version is no longer served says so to its app (the
web client's state `outdated`, the phone kits' `updateRequired`), and a phone app below the service's
oldest protocol is answered `APP_TOO_OLD` (HTTP 426, with the oldest it takes in `min`).

**A kit and the service.** A kit needs a service of its own release or a later one: upgrade the
service first, then the kits.

## Deprecation

Something is deprecated when a better way exists and it will go in a later major version. The rule:

1. **Said where you will see it.** A deprecation is announced in the changelog's section of the
   release that makes it, under "Deprecated", with what replaces it; the reference marks it
   "Deprecated since `<release>`".
2. **It keeps working.** A deprecated field, callback, call or event works exactly as before for
   the rest of its major version: a contract's major version never removes anything.
3. **The old major version stays.** When a new major version of a contract is released, the old one
   is served beside it for at least **six months**, and for as long as a tenant still on it has not
   been given a way to move. The date it ends is announced in the changelog at least **90 days**
   before.
4. **Phone apps get longer.** An installed app cannot be updated at once. A protocol version the
   phone kits speak is served as long as the oldest app version a tenant still supports speaks it;
   the service has an oldest call protocol it takes, and a phone app below it is answered
   `APP_TOO_OLD` (HTTP 426) and its call opens in its page instead of failing.
5. **The kits' own interfaces** (the JavaScript, Kotlin and Swift functions of the packages) follow
   the release's version: before 1.0.0, a minor release may change them, always said under "Changed"
   or "Removed" in the changelog with what to do instead; from 1.0.0, only a major release removes
   something, after a minor release that deprecated it.

**Who the rule is for.** The six months and the 90 days protect a tenant that is not the operator's
own, and bind every major version from version 2 on. Version 1 of the protocols and of the host
interfaces had one tenant, the operator's own app; its owner moved it to version 2 in one release
(0.10.0) and ended version 1 with it, with no time beside.
No outside tenant was ever on version 1.
