# EnigmaLS: a developer's guide

EnigmaLS gives an app calls, meetings and end-to-end encrypted messaging, inside the app's own
pages and phone apps. It gives the framework and the interfaces; the web kit draws nothing and says no
word to a person. Your app keeps its screens, its words, its theme, its accounts and its sign-in.


This guide is the entry to every document for developers. Two samples show it all with a made-up
app (the tenant `sample`, three made-up people): one in plain JavaScript and one in React
([`samples/`](../samples/)), with the app's server. They run against a service where the app has a
tenant. The guide follows them.

## Start here

| You want to | Read |
| :--- | :--- |
| Connect your app's server: tokens, callbacks, the host API, events | [Quick start: your server](quickstart/host-server.md) |
| Add messaging and calls to your pages, plain JavaScript or React | [Quick start: your pages](quickstart/web.md) |
| Ring your Android app like a phone call | [Quick start: Android](quickstart/android.md) |
| Ring your iPhone app like a phone call | [Quick start: iPhone](quickstart/iphone.md) |
| Prove your server keeps the contract, in your tests and CI | [The host check](reference/host-check.md) |
| Look up a field, a callback, an event or a version | [The reference](reference/README.md) |
| Know what may change between versions, and how things are retired | [Versions and deprecation](reference/versions.md) |
| Know what is encrypted, and what the service can see | [Security overview](security-overview.md) |
| Read what was released | [`CHANGELOG.md`](../CHANGELOG.md) |

## What runs where

| Part | Runs | Holds |
| :--- | :--- | :--- |
| The service (`enigmals-service`) | a server of whoever runs it: calls, messaging, the key directory | no private key, no message's words (they are sealed on the devices) |
| The host kit (`@essiarab/enigmals-host`) | **your app's server** | the call token, the host interfaces' contracts and fixtures, the events' readers, [the host check](reference/host-check.md) |
| The web kit (`@essiarab/enigmals-web`) | **your app's pages** | the client (`createClient`), the encryption engine in a worker with its WebAssembly core, React hooks, the call engine and its hooks, call links, rooms, the bridge to your phone app |
| The Android kit (Maven `com.essiarab.enigmals:enigmals`, `-callscreen`, `-twa`, `-core`) | **your Android app** | the phone's call engine, Telecom, the ring's notifications, the default call screens (optional), a Trusted Web Activity's entries (optional): [Android](quickstart/android.md) |
| The iPhone kit (the Swift package `EnigmaLS` at a release's tag: `EnigmaLSShell`, `EnigmaLSCallScreen`, `EnigmaLSNotify`, `EnigmaLSBroadcast`, `EnigmaLSCore`) | **your iPhone app** | the phone's call engine, PushKit and CallKit, the default call screen (optional), the notification and screen share extensions' bodies: [iPhone](quickstart/iphone.md) |

Keys are made and kept only on the person's device, by the web kit's engine, under your site's
origin. Your code never sees a private key: the client answers state and codes, never a key.

The kits are open source under the Apache-2.0 licence and published together, with one version
number for all ([versions.md](reference/versions.md)): the host kit and the web kit on npm, the
Android kit on Maven Central (its minor releases, x.y.0, alone), the iPhone kit as a Swift package from https://github.com/essiarab/enigmals-sdk, which
also holds the phone kits' sources, these documents and the samples (the host kit's and the web
kit's code is in their npm packages). The service's own code is not public.


## The host server

Your server does three things (`samples/host/server.js`, about 250 lines with the pages' serving), and proves them with a fourth. Step by step for your own app: [Quick start: your server](quickstart/host-server.md).

**1. Your tenant.** The service knows your app as a tenant: its id, a display name, a shared secret
(at least 32 characters, its own: never your session secret), the address of your callbacks, the
origins your pages are served from, the languages your people use, and later your phone apps. The
service's operator sets them in its environment (`CALLS_TENANT_<ID>_…`, `.env.example`), with
the codes of your own word to your pages (`_NOTICES`, none by default).

**2. The call token.** Beside every session you give a person, sign a call token with the host kit
and hand it to your page; the page hands it to the kit, which sends it to the service only:

```js
const { signCallToken } = require('@essiarab/enigmals-host/calls/tokens');
const token = signCallToken({ id: 'sample', secret: process.env.SAMPLE_SECRET }, { user: person.id, sid: session.id });
```

A token lives an hour at most; give a new one when you refresh your own session. The service takes
it only from a page served from an origin your tenant lists. For a session you have not confirmed yet, add
`calls: false`: it has messages and no calls (`docs/design/call-host-interface.md`, section 2).

**What your server says is yours, in protocol 2** (the service speaks it alone from 0.10.0:
[versions.md](reference/versions.md)):

- **Ids are your own**, opaque: 1 to 64 of `A-Z a-z 0-9 _ -`, never starting with `guest_` (the
  service's call link guests). The service compares them and reads nothing in them.
- **A call's `context`** is your own flat object of strings (at most 8 names, 512 bytes): the page
  sends it, your `authorize` checks it, and the service keeps it and gives it back unread (the ring,
  the missed call, the phone's session, every event). A group's call says `groupId` beside it.
- **Your rules come in `authorize`'s `policy`**: the relay's time limit (`relayLimit: { warnS,
  limitS }` of relayed time, or `null`), held while nobody in the call is `relayExempt`; and the
  standing notices a call may show (`notices`: the protocol words `assistant`, any other code comes
  with your `text`), which you turn on and off with the host API's `notices` (`call-notice` on the
  call screen). Without a `call`, `notices` is your own word to the person's pages (`host-notice`,
  for a code of your tenant's notice codes), and (2.1, from release 0.12.0) to up to 500 people's at
  once (`users`), answering who of them has a page on screen (`shown`): your live events need no
  socket server of your own.
- **Presence is yours to turn on** (2.1, from release 0.12.0): answer the optional `presence`
  callback (a viewer's own standing, and which of the people their page asks about they may see)
  and the service works out statuses (`online`, `away`, `busy`, `in_call`, `offline`) from the
  connections it holds (`away` once every page of the person says it is idle, which your page tells
  with `client.presence.idle`, or the kit by its own rule with the client's `presence.idleAfterMs`,
  from 0.18.0); tell it a person's choice with `presence/set` (or, calls 2.4 from release 0.19.0, have
  the service keep the choice for your tenant: your pages then choose with `client.presence.choose`)
  and a change of who sees whom with `presence/refresh`. What it
  sees and keeps of it: [the security overview](security-overview.md#what-the-service-sees).
- **GIFs and link previews in the chat** (from release 0.17.0): the service's chat extras, each off
  for your tenant until the service's operator switches it on (link previews; a GIF provider, the
  name of the setting that holds its key, and a rating). Your pages offer them with
  `client.extras` (`status`, `gifs`, `preview`) or the hooks `useChatExtras`, `useGifs` and
  `useLinkPreview`; your server does nothing. What each tells whom:
  [the security overview](security-overview.md#what-the-service-sees).
- **A pair room for a context of yours** (calls 2.2, from release 0.13.0): two people who see each
  other with nothing ringing and no call lock (a practice session, an appointment). Your `room`
  callback answers each entry (`kind: 'pair'`, your `context`) and the name the other side sees;
  the kit's `usePairRoom` does the rest. Tell it whom the person meets (`person`, from 0.34.0), and each
  side's connection is signed and checked. Pair rooms are off for a tenant until the service's
  operator switches them on (a host of 2.0 or 2.1 is never asked `kind: 'pair'`); until then an
  entry is refused `not_enabled`. As in any peer-to-peer call, each browser learns the other's
  network addresses (the ICE candidates pass through the service, which sees them too): the other
  side is told a first name and never an account id, but a first name is not anonymity.
- **Who is in which call** (calls 2.2, from release 0.13.0): the host API's `calls/of { users }`
  reads the call each person is in now from the service's own call locks (`kind`: `pair` for a
  two-person call, which is not a pair room; `meeting` for a small meeting; `room` for an HD room),
  so you keep no copy of it from the events. A pair room or a link meeting holds no lock and is
  not listed.
- **Your notifications, delivered by the service** (calls 2.3, from release 0.15.0): the host API's
  `push/send` takes up to 100 people a call, each with the words you wrote for them in their
  language (`title`, `body`, `url`, `tag`, `badge`, `urgent`; a phone's own words, or none), and
  sends each to the browsers and phone apps the person registered with the service (`client.push`):
  you keep no subscriptions and no sender. The service sees the text you send while it sends it
  and keeps none. A ring's notification can be the service's too: `authorize`'s `policy.ringPush`
  (the caller's name, Answer and Decline, its end and its missed call, in the callee's language).
- **What your tenant may have the service keep, so that you keep no copy** (each off until your
  tenant's record turns it on; [your server](quickstart/host-server.md) has the steps): a two-person
  call's caption lines, sealed and deleted after your hours (`policy.keepLines`), the person's
  presence choice, the unread reminder (`conversation.unread`) and group conversations (calls 2.4,
  messaging 2.3 and 2.4, from release 0.19.0); your people's phones and their quiet hours for
  notifications (calls and messaging 2.5, from release 0.20.0). What the service then holds:
  [the security overview](security-overview.md#what-the-service-sees).
- **A locator is yours**: `authorize`'s `path` and `peerPath`, `notify`'s `url` (a path of your
  site, a deep link, a screen's name), handed to your apps unchanged; the service and the kits make
  none.
- **Older clients are refused, and told so**: a socket that does not say `v: 2` is refused with the
  code `protocol` (the web kit's state `outdated`); a phone app below protocol 2 is answered `426`
  (the phone kits' `updateRequired`). Your pages and apps word it: an update is needed.

**3. The callbacks.** The service asks your server, on your internal network, what only you know:
`POST <your host>/internal/call-host/v2/<name>` and `/internal/msg-host/v2/<name>` (the
calls' host interface <!-- version: calls -->2.9<!-- /version --> and messaging's <!-- version: messaging -->2.13<!-- /version -->,
`v: 2` in every message), JSON both ways, with a host token in `Authorization: Bearer` that you check with `verifyHostToken`. The sample answers:

| Callback | The question | The sample's answer |
| :--- | :--- | :--- |
| `authorize` | may this person call these people, and who are they? | everyone may call everyone |
| `people` | names, pictures and languages of these ids | its three people |
| `device` | whose phone is this token? | none (404) |
| `translate` | this caption line, for this reader | none |
| `presence` (optional) | this viewer's standing, and which of these people they may see | none (404): presence off |
| `converse` | may this person open this conversation, and who is in it? | `dm:<id>:<id>` of two of its people |
| `notify` | what does a message notification say, and to whom? | the writer's name and "New message", in its own words |

Three more callbacks are optional and the sample has none of them: the calls' `members` (whom a person may
ring with a group's call) and `room` (rooms and pair rooms), and messaging's `group` (2.4: who may bring whom
into a group the service keeps).

The contracts, with a fixture for every case: [call-host.md](reference/call-host.md),
[messaging-host.md](reference/messaging-host.md), and `@essiarab/enigmals-host/fixtures/*`.

**4. The check.** Run [the host check](reference/host-check.md) against your server: it asks every
case of the fixtures as the service would, and checks your lock. The sample passes every check:

```sh
SAMPLE_SECRET=<32 characters or more> ENIGMALS_URL=<the service's address> node samples/host/server.js &
ENIGMALS_TENANT_SECRET=<the same> npx enigmals-host-check --url http://localhost:5098 --tenant sample
```


What you never get: a key, a recording, or a message's words. The one exception is a report: the
reporter's own device gives the service the keys of the messages it chose, the service opens exactly
those, and your server collects them (`reports/evidence`).

## The web

Step by step for your own pages: [Quick start: your pages](quickstart/web.md).

**Install.** `npm install @essiarab/enigmals-web@<version>` from the public npm registry, with no
token: the kits are open source under the Apache-2.0 licence. It is ES modules for a bundler (Vite,
webpack): the engine's worker and the WebAssembly are loaded by `new URL(..., import.meta.url)`. The
samples have no bundler, so their server serves the kit's modules (from the installed web kit, or
from the service's repository there), wraps its CommonJS files and React as modules, and maps
`react` with an import map; your bundler does all of that itself.

**A client per signed-in person** (`samples/web/plain/app.js`):

```js
import { createClient } from '@essiarab/enigmals-web';
import { startEngineTab } from '@essiarab/enigmals-web/keys/engine/store/leader.js';
import { io } from 'socket.io-client';
// The engine's worker, as Vite builds it (another bundler has its own way to name a worker)
import EngineWorker from '@essiarab/enigmals-web/keys/engine/store/entry.js?worker';

const client = createClient({
  service: { url: settings.serviceUrl, tenant: settings.tenant },   // your configuration, never a constant
  auth: { user: me.id, token: () => callToken, refresh: renewMySession },
  connection: { io },                                                // the kit opens and keeps the socket
  engine: {
    start: startEngineTab,
    createWorker: () => new EngineWorker()
  }
});
// ...
client.close();   // on sign-out; a new client for the next person
```

**Conversations by your own keys.** A conversation is named by your key (the sample's
`dm:<id>:<id>`); the service asks your `converse` who is in it. Open a page's conversation, draw
its snapshot, send:

```js
const thread = client.thread([{ key: `dm:${[me, peer].sort().join(':')}` }]);
thread.subscribe(() => draw(thread.getSnapshot()));   // records, pending sends, unread, sendable
await thread.send({ v: 1, t: 'text', text });          // sealed on this device; answers { ok } or { ok: false, code }
```

A conversation asked for before the connection came answers `refused` (`unavailable`): ask again
when the client's `connection` event says it is up (`thread.reopen()`), as both samples do.

**React** (`samples/web/react/app.js`): put the client in `<EnigmaLSProvider client={client}>` and
use the hooks of `@essiarab/enigmals-web/react`: `useConversation({ key })`, `useConversations()`,
`useUnread()`, `useConnection()`, `useIdentity()`, `useBackup()`, `useDevices()`, `useLinks()`,
`useMsLeft()`, `usePresence(ids)`, `useHostNotice(code, handler)`, `useChatExtras()`, `useGifs(query)`,
`useLinkPreview(url)`, `useLinkQa(code)`, `useGroups()`, `useQuietHours()`, and others beside them. They answer state and functions,
never an element. React is an optional peer: the root entry loads none.

**A group of 256** (`samples/web/large/`, from release 0.23.0): the roster searched by name and
drawn a screen at a time (`useGroupMembers`, `useWindowRows`), names and pictures from your own
lookup (`ClientConfig.people`, `usePeople`), roles and settings (`useGroup`'s `role`, `settings`,
`powers` and actions), mentions (`useMentions`), "Seen by" (`useReads`), a conversation's
notifications (`useNotifySetting`), typing as names for two and a count beyond, the call's
picker (`useCallPicker`), and the group's call: started with the people picked, asked to join from
its bubble (`useGroupCall` of the call engine's hooks). The page runs on a made-up service and
made-up engines inside it, so it opens with no stack
(`http://localhost:5098/samples/web/large/`, or any server of the sample host). Step by step:
[Quick start: your pages](quickstart/web.md#8-groups-of-up-to-256).

**Words are yours.** The kit shows nothing and holds one sentence only: the protocol's standing
notice `assistant`, in six languages, which `standingText` gives your call screen. An error is a
code (`unavailable`, `refused`, `rate_limited`, ...); an event carries data. Your pages word both,
in your languages. `busy` (from 0.23.1, a group's change: others kept changing the group at that
moment) and `unavailable` mean the same to the person: nothing was done, try again in a moment
("Try again"); `refused` and `not_found` are not worth trying again. The packages are checked for it at every release: no other user-facing sentence,
no domain, no host app's name (`scripts/release/pack.mjs`, `checkContent`).

**Encryption on the device.** The first time a person signs in on a device, the engine makes the
device's keys and publishes its public half (`client.encryption`: `identity.state` becomes `ready`).
A second device of the same person starts `new`: it is linked from a first device
(`client.devices.link`) or restored from the backup (`client.backup`), both screens of yours.
What is sealed and how: [the security overview](security-overview.md).

**Call links** (`client.links`, `createLinkGuest`): a person makes a link that rings them for a few
minutes from anyone who opens it; the guest has no account. The link's token is the kit's, its
address on your site is yours (the samples' `guest.html#<token>.<ownerKey>`). Keep `ownerKey` after the `#`: with
it the guest's page can check that the call reached the link's maker
([web quickstart](quickstart/web.md)).

**Your phone app** (`createShell`): when your site runs inside your own iPhone or Android app, the
bridge hands two-person calls to the app's native call engine, holds a ring the app takes, and
reads the call checklist. Every name of your app (package, intent schemes, plugin) is its
configuration.

## Where next

- [The reference](reference/README.md): every callback, host API call, event and socket event, made
  from the contracts, with the versions served today.
- [The phone quick starts](quickstart/android.md) ([iPhone](quickstart/iphone.md)): calls that ring
  like phone calls.
- [Versions and deprecation](reference/versions.md): what may change, and how things are retired.
