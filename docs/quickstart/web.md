# Quick start: your pages

The web kit, `@essiarab/enigmals-web`, gives your pages end-to-end encrypted messaging, the keys of
each device, two-person calls, small meetings, rooms and call links. It draws nothing and says no
word: you keep your screens, your words and your theme; the kit gives state, functions and codes.
Two samples use it, one in plain JavaScript and one in React: [`samples/web/`](../../samples/web/).

Before this page: your server signs a call token for each person
([your server, step 3](host-server.md#3-sign-a-call-token-for-each-person)).

## 1. Install

From the public npm registry, like the host kit
([your server, step 2](host-server.md#2-install-the-host-kit)); no token is needed:

```sh
npm install @essiarab/enigmals-web@<version> socket.io-client
```

It is ES modules for a bundler (Vite, webpack, Rollup...), with type declarations. The encryption
engine's worker and its WebAssembly are loaded with `new URL(..., import.meta.url)`, which your
bundler resolves; nothing else to configure. React is an optional peer: only the `react` entries load
it.

| Entry | What |
| :--- | :--- |
| `@essiarab/enigmals-web` | `createClient`, framework-free: the connection, keys and devices, backup, conversations, messages, notifications, call links, rooms; `createLinkGuest`, `createRoomGuest`, `createShell` |
| `@essiarab/enigmals-web/react` | `EnigmaLSProvider` and hooks over the client |
| `@essiarab/enigmals-web/calls/engine` | the two-person call engine, framework-free |
| `@essiarab/enigmals-web/calls/react` | React hooks over the call engine: `useCall`, `useMesh`, `useCallQuality`, `useCallDevices`, `useCallGlance`, `useRemotePointer`, `useLiveTranscript` |
| `@essiarab/enigmals-web/calls/rooms` | the parts of rooms (HD meetings) below the client's `client.rooms` |
| `@essiarab/enigmals-web/keys/engine/<path>.js` | the encryption engine: start it with `keys/engine/store/leader.js`; its worker is `keys/engine/store/entry.js` |

## 2. A client for each signed-in person

```js
import { createClient } from '@essiarab/enigmals-web';
import { startEngineTab } from '@essiarab/enigmals-web/keys/engine/store/leader.js';
import { io } from 'socket.io-client';
// The engine's worker, as Vite builds it (another bundler has its own way to name a worker)
import EngineWorker from '@essiarab/enigmals-web/keys/engine/store/entry.js?worker';

const session = await (await fetch('/api/enigmals/token')).json();   // your server: { token, service }
let token = session.token;

const client = createClient({
  service: session.service,                                   // { url, tenant }: your configuration, never a constant
  auth: {
    user: me.id,
    token: () => token,
    refresh: async () => { token = (await (await fetch('/api/enigmals/token')).json()).token; }
  },
  connection: { io },                                         // the kit opens the socket and keeps it connected
  engine: { start: startEngineTab, createWorker: () => new EngineWorker() },
  language: () => document.documentElement.lang
});

client.on('connection', ({ connected }) => showOnline(connected));
// The service speaks another protocol than this kit (a newer service, an older page): reload for a newer kit
client.on('outdated', () => offerReload());
// Your server's own word to your pages (host-notice: a transcript is ready, say), handed on unread
client.on('hostNotice', ({ code, data }) => onYourNotice(code, data));
// at sign-out:
client.close();
```

The kit speaks protocol 2: its socket says `v: 2` in its handshake. A service that speaks another
version refuses it, and the client is `outdated` (its event, `client.connection.outdated()`,
`useOutdated()` in React): nothing is tried again, and your page reloads for a newer kit when no
call runs and nothing is being written, or offers the reload.

The first time a person signs in on a device, the engine makes the device's keys and publishes
their public half (`client.encryption`: `identity.state` becomes `ready`). A second device of the
same person starts as `new`: link it from a first device (`client.devices.link`) or restore it from
the backup (`client.backup`). Both are screens of yours; the kit gives their steps and codes.

## 3. Conversations and messages

A conversation is named by your key (`dm:<id>:<id>`, `order:<id>`, `group:<id>`, ...). Your server's
`converse` says who is in it ([messaging-host.md](../reference/messaging-host.md)). Ids are yours
and opaque to the service: 1 to 64 of `A-Z a-z 0-9 _ -`, compared, never read; a direct
conversation's two ids are in the order of their bytes (JavaScript's default `sort()`).

```js
const thread = client.thread([{ key: `dm:${[me.id, peer.id].sort().join(':')}` }]);
thread.subscribe(() => draw(thread.getSnapshot()));   // records, pending sends, unread, whether it can send
const sent = await thread.send({ v: 1, t: 'text', text });   // sealed on this device
if (!sent.ok) say(sent.code);                          // a code ('refused', 'rate_limited', ...): your words
```

A conversation asked for before the connection is up answers `refused` (`unavailable`): ask again
(`thread.reopen()`) when `client.on('connection')` says it is connected, as the samples do.

**In React**, put the client in a provider and use its hooks; they return state and functions,
never an element:

```jsx
import { EnigmaLSProvider, useConversation, useUnread } from '@essiarab/enigmals-web/react';

<EnigmaLSProvider client={client}><Inbox /></EnigmaLSProvider>

function Chat({ chatKey }) {
  const thread = useConversation({ key: chatKey });   // thread.records, thread.pending, thread.unread, thread.send, ...
  return <Lines records={thread.records} pending={thread.pending} onSend={(text) => thread.send({ v: 1, t: 'text', text })} />;
}
```

The hooks: `useConversations`, `useConversation`, `useSend`, `useTyping`, `useUnread`, `useRow`,
`useLater`, `useFiles`, `useSearch`, `useIdentity`, `useBackup`, `useDevices`, `useConnection`,
`useOutdated`, `useEngineEvent`, `useLinks`, `useRooms`, `useRoom` and more: [the samples' React app](../../samples/web/react/app.js)
uses the common ones.

## 4. Two-person calls

The call engine speaks to the service over a Socket.IO socket and asks the service for the call's
relay servers. With React:

```jsx
import { io } from 'socket.io-client';
import { useCall } from '@essiarab/enigmals-web/calls/react';

// The protocol's version rides the handshake: a socket without it is refused
const socket = io(session.service.url, { auth: (send) => send({ token, v: 2 }), transports: ['websocket'] });

const callConfig = {
  self: me.id,
  tenant: session.service.tenant,
  media: {
    open: (want) => navigator.mediaDevices.getUserMedia(want),
    display: () => navigator.mediaDevices.getDisplayMedia({ video: true }),
    stream: (tracks) => new MediaStream(tracks)
  },
  servers: async (intent) => {                          // { peer } | { meeting } | { group }
    const query = new URLSearchParams({ call: '1', ...intent });
    const answer = await fetch(`${session.service.url}/api/calls/ice-servers?${query}`, { headers: { 'x-call-token': token } });
    return answer.ok ? answer.json() : null;
  }
};

function CallButton({ peer, order }) {
  // context: your own flat object of strings about the call (at most 8 names, 512 bytes), or none;
  // your server's authorize checks it, and the ring, the missed call and the events carry it back
  const call = useCall({ config: callConfig, socket, peer: peer.id, context: { order: order.id }, onNotice: (notice) => say(notice) });
  if (call.incomingCall) return <Ringing onAnswer={call.acceptCall} onDecline={call.declineCall} />;
  if (call.showVideoCall) return <CallWindow call={call} />;   // call.localVideoRef, call.remoteVideoRef, call.toggleMic, call.hangUp, ...
  return <button onClick={() => call.startCall({ camera: false })}>{words.call}</button>;
}
```

A call screen MUST show the call's standing notices while they are on (`call.standingNotices`:
`{ from, code, text? }`, from your server's `notices` call): `standingText(notice, { lang, name })`
of `@essiarab/enigmals-web/calls/react` words the protocol's one code, `assistant`, in the kit's six
languages, and gives your server's `text` for any other. The relay's time limit is your server's
numbers (`authorize`'s `policy.relayLimit`): `call.relayWarning` says the minutes left at its
`warnS`, and the call ends at its `limitS`. A caption line's speaker is its `from`
(`useLiveTranscript({ self: me.id, ... })`'s lines): name it by the name you hold for that person.

Give the client the same socket so that one connection carries both (`connection: { socket }`
instead of `{ io }`; `client.connection.use(socket)` when you replace it). Without React, the engine
is `createCallEngine(config)` of `@essiarab/enigmals-web/calls/engine`: `attach(socket)`,
`start(peer, { media, context })`, `answer()`, `hangUp()`, `subscribe(render)`, `snapshot()`, and
`takeLock(answer)` for the answer to your page's own `call-state` ask (as it connects and comes back
to the screen), so that a window that opens during a call shows its standing notices.

Every notice and end reason is a code; your page words it in its language.

## 5. Call links, meetings, phones

- **Call links** (`client.links`, `createLinkGuest`): a person makes a link that rings them for a
  few minutes from anyone who opens it; the guest needs no account. The link's address on your site
  is yours ([the sample's guest page](../../samples/web/guest.html)).
- **Rooms** (`client.rooms`, `useRooms`, `useRoom`): HD meetings with a record in the service, its
  guests and its recording on the device.
- **Your phone app** (`createShell`): when your site runs inside your own iPhone or Android app,
  two-person calls go to the phone's call engine and ring like phone calls
  ([Android](android.md), [iPhone](iphone.md)). Your server's status answer for the phone says the
  call protocol its app speaks (`calls: 2`) and, for an app too old to take calls, `update: true`:
  the bridge's state is then `outdated`, and your page shows your own card asking for the update.

## 6. Presence and your server's live notices

From release 0.12.0 (host interfaces 2.1). When your server answers the `presence` callback
([your server, step 4](host-server.md#4-answer-the-callbacks)) and tells the service a person's
choice and who sees whom with its calls ([step 6](host-server.md#6-tell-the-service-what-changes-on-your-side)),
the kit keeps the statuses of the people a page shows, on the connection it already holds. Your
server's live notices come as `hostNotice`.

Whatever your server answers, the kit tells the service whether the page is on screen (`visibility`,
at each connection and change): that is what `shown` and `presence/shown` read for your pushes.

```js
// Framework-free: over the client, or createPresence(socket) over a socket your page keeps itself
client.presence.of(['emp_Ana-01', 'emp_Ben-02']);   // asks (batched in one question a tick) and watches
client.presence.subscribe(() => {
  const ana = client.presence.status('emp_Ana-01');   // { s: 'online' | 'away' | 'busy' | 'in_call' | 'offline', u? } or null
  drawDot('emp_Ana-01', ana);                          // null: not known (the connection is down): draw nothing
});
// `away` needs every page of the person to have said idle, and the kit says it only when you call
// this: a tab that is hidden but not told idle stays `online`. Your rule, for example:
const idleAfter = 5 * 60e3;
let timer = setTimeout(() => client.presence.idle(true), idleAfter);
const active = () => { clearTimeout(timer); client.presence.idle(false); timer = setTimeout(() => client.presence.idle(true), idleAfter); };
for (const event of ['pointerdown', 'keydown']) addEventListener(event, active);
addEventListener('visibilitychange', () => (document.hidden ? client.presence.idle(true) : active()));
```

```jsx
import { usePresence, useHostNotice } from '@essiarab/enigmals-web/react';

function Team({ ids }) {
  // on: true once the service answered with statuses; false while there are none to show (your
  // server has no presence, the person hides, they asked too often, or your callback failed); null
  // until the first answer
  const { statuses, on } = usePresence(ids);
  useHostNotice('board-changed', ({ board }) => reloadBoard(board));
  return ids.map((id) => <Person key={id} id={id} status={statuses[id]} noStatus={on === false} />);
}
```

- A status is never `offline` because the connection dropped: it is `null` then. A notice is not
  replayed: when the connection comes back, read again what your page shows.
- `usePresence` reads statuses only: it says nothing of idle. Call `client.presence.idle()` as above.
- `client.presence.state().own` (and the hook's `own`) is `null` until your server calls
  `presence/set` for the person while this page is connected: it is not sent at connection. Read the
  person's current choice (available, busy, hidden) from your own server, which holds it.
- `busy` has `u` (its end, ms) when your server gave one; a Busy with no end has none.

## Words are yours

The kit shows nothing, and holds no domain, no app name and one sentence only: the protocol's
standing notice `assistant`, in six languages, which `standingText` gives your call screen (step 4).
Each release's packages are checked for it. An error is a code (`unavailable`, `refused`,
`rate_limited`, ...), an event carries data, and a notice is a code. Your pages word all of them, in
your languages.

## Next

- [The developer's guide](../guide.md): how the parts fit, with both samples.
- [Android](android.md), [iPhone](iphone.md).
- The protocols your pages speak through the kit: [call-protocol.md](../reference/call-protocol.md),
  [messaging-protocol.md](../reference/messaging-protocol.md).
