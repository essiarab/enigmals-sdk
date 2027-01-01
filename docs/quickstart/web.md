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
| `@essiarab/enigmals-web/calls/react` | React hooks over the call engine: `useCall`, `useMesh`, `useCallQuality`, `useCallDevices`, `useCallGlance`, `useRemotePointer`, `useLiveTranscript`, `useBursts` |
| `@essiarab/enigmals-web/ai`, `ai/react`, `ai/worker` | AI on the device (`createAi`): captions recognised in the page by kit-shipped open models in your worker (`serveAiWorker` with the runtime you install), a call's captions, consent and transcript; `useAiCapability`, `useCallAi` |
| `@essiarab/enigmals-web/calls/media`, `calls/media/react` | the call screen's media helpers and their hooks (step 4, "Blur, voice isolation, devices and the rest") |
| `@essiarab/enigmals-web/calls/reach` | the reach sensor, which the client starts itself when you give it `reach` |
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

**A start without a connection** (from 0.30.0). The client keeps the person's chats, the names your `people` lookup gave and the
last lines on the device, sealed, and has them before the service answers: `client.conversations.list()`, a thread's `records`. What the
person writes waits. For that your page has to get as far as `createClient` without your server:

- its files must load without a network: an app that brings them with it, or a service worker;
- keep `session.service` and the person's id yourself (`localStorage`) for the next start, and make the client with them where your
  server does not answer. Give no old token (`token: () => null`): `refresh` is asked for a new one as the connection is made;
- forget both at sign-out, where `client.devices.signOut()` erases what the client kept.

Without a connection for more than 30 days a device shows none of it until it connects again, and none of it once your server refused
the session (`refresh` rejects with 401 or 403). `offline: false` keeps no list, names or groups; files and words that wait to be sent are kept all the same.

The kit speaks protocol 2: its socket says `v: 2` in its handshake. A service that speaks another
version refuses it, and the client is `outdated` (its event, `client.connection.outdated()`,
`useOutdated()` in React): nothing is tried again, and your page reloads for a newer kit when no
call runs and nothing is being written, or offers the reload.

The first time a person signs in on a device, the engine makes the device's keys and publishes
their public half (`client.encryption`: `identity.state` becomes `ready`). A second device of the
same person starts as `new`: link it from a first device (`client.devices.link`) or restore it from
the backup (`client.backup`). Both are screens of yours; the kit gives their steps and codes.

**Edits left by old deletions** (0.31.1). Until 0.30.0 a deleted message went from the service, but the versions of it that
its edits had made stayed there, sealed: nobody but the people in the chat could ever read them. `eraseOldEdits: true` beside
`engine.start` has each person's own device clear them out: only those of messages that person deleted themselves, each device
ten a minute at most, going on after a reload. **It is for good and for everybody, and cannot be undone**, so it is off unless
you say it, and needs the service of 0.31.1 first. `client.on('old-edits', ({ erased, done }) => …)` says how many went, and
`done` that this device has looked through all it holds; your problem report has a line of it (`diagnostic`, code
`old-edits`). It looks again at each start, for older messages may reach a device later (after a restore, or as somebody
scrolls back). It is no promise that nothing is left: what no device of the person's holds or can open stays.

A browser in Lockdown Mode has no place for keys. The client works there without messages:
`client.encryption.getState().problem` is `'unsupported'`, `identity` stays null and a send fails with that code. Say it
where the messages would be (the ready-made screens do); calls go on.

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

What was written without a connection stands in `pending`, also after a restart. A `failed` one there says why by its
`code` and waits for `thread.retry(clientId)` or `thread.discard(clientId)`. Three codes mean that it was not sent by
itself on purpose: `new_people` (somebody new is in the chat), `new_chat` (the chat was started again) and
`written_before` (it is more than a day old: say when, `at`). One with `waits: true` (`timeout`) goes by itself as a connection comes.

A message with files (`thread.sendFile`, `thread.sendFiles`) is kept on the device, sealed, while its files go up: where the
page is gone before they are, the next start sends it. A page of your own shows what is left, and why:

```js
client.waitingFiles.subscribe(() => drawWaiting(client.waitingFiles.getState()));
// [{ id, conv, key, names, text, at, state: 'waiting' | 'sending' | 'failed', code, done, again }]
client.waitingFiles.retry(id);   // one that failed and may go: `again` (its bytes are there)
client.waitingFiles.drop(id);    // not sent
```

Beside the three codes above, `too_old` (it could not be sent for 7 days) and `incomplete` (the page went before the files were
kept) mean that the files have to be chosen again. An answer of `sendFile` that says it failed keeps nothing. To hold files back
yourself, keep them first (`thread.keepFiles(files)`) and send them with the `clientId` it answers.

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
`useOutdated`, `useEngineEvent`, `useLinks`, `useRooms`, `useRoom`, `useLinkQa` and more: [the samples' React app](../../samples/web/react/app.js)
uses the common ones. `useTyping` stops this person's typing by itself 1.5 s after the last key, and
a send cuts a reply's quoted snippet to what every device takes (`snippetOf`): a page keeps no
timer or cut of its own.

## 4. Two-person calls

The call engine speaks to the service over a Socket.IO socket and asks the service for the call's
relay servers. With React:

```jsx
import { useCall } from '@essiarab/enigmals-web/calls/react';
import { useSocket } from '@essiarab/enigmals-web/react';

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
    // the service's door with the person's token, refreshed once on a 401
    return client.request('GET', `/api/calls/ice-servers?${query}`).catch(() => null);
  }
};

function CallButton({ peer, order }) {
  const socket = useSocket();                           // the client's connection (section 2), null until it connected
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
(`useLiveTranscript({ ai, engine: call.engine, self: me.id, ... })`'s lines): name it by the name you hold for that person. Captions are recognised on the device only, by the AI entry (`ai`, below): without it nothing is recognised.

One connection carries the client and the calls: `useSocket()` is the client's socket of the moment
(without React, `client.connection.socket()` and the client's `socket` event). A page that keeps its
own socket gives it to the client instead (`connection: { socket }` in place of `{ io }`, with
`auth: { token, v: 2 }` in its handshake; `client.connection.use(socket)` when it replaces it).
Without React, the engine
is `createCallEngine(config)` of `@essiarab/enigmals-web/calls/engine`: `attach(socket)`,
`start(peer, { media, context })`, `answer()` (`answer({ camera: false })`, a video call with the voice alone, since 0.30.0), `hangUp()`, `subscribe(render)`, `snapshot()`, and
`takeLock(answer)` for the answer to your page's own `call-state` ask (as it connects and comes back
to the screen), so that a window that opens during a call shows its standing notices.

**Who is at the other end** (0.32.0). Give the engine the person's keys with `identity: client.callIdentity` in
`callConfig`, where the client has its encryption engine: each side's device then signs its end of the
connection, and the other side checks it. The snapshot's `security` (`call.engine.snapshot()`) is
`verified` when a device of that person signed it, `unchecked` when their app does not sign (a
phone kit from before 0.34.0, or a phone whose key is not on the person's list yet) or it could not be checked now; of such a call, say nothing special: a signature that somebody took off on the way looks the same. A signed connection that was changed on its way
is refused, and the call ends with the notice `{ kind: 'unsafe', from }`. A page that hands a ring in with `ring()` passes the whole of what `incoming-call` said, its `e2e` too. Needs the service of 0.32.0.

A **pair room** does the same where you say whom the person meets: `usePairRoom(context, { person })`, with the other's account id from your own server, on both pages (0.34.0). Its `security` is
`verified` or `unchecked`, and `error` is `unsafe` where the connection was not theirs. A **call link's guest** has no account; they check the maker by the link (0.34.0). `client.links.create()`
answers an `ownerKey` beside the token: put it in the address after the `#`, and in the guest's page give the engine

```js
import { guestIdentity } from '@essiarab/enigmals-web/keys/engine/identity/guest.js';

const started = await guest.start({ name, media: 'audio' });
const identity = guestIdentity({ ownerKey, guest: started.guestId }); // in callConfig
```

From 0.35.0 this holds for a call the maker takes in your phone app too, once the phone signs its calls
(`client.native.signCalls`): the web kit says it for that phone's key by itself, for 30 days at a time. The service goes first.

Every notice and end reason is a code; your page words it in its language.

### Captions on the device

Captions are recognised on the person's own device, by open models the kit ships, never by the
browser's own recognition and never by a server. You install the
inference runtime (Transformers.js) and give the kit a worker of your own that serves it; you name
where the model files are (EnigmaLS's models' address, from your settings: add it to your page's
Content-Security-Policy `connect-src`, nothing else is new); you serve ONNX Runtime's WebAssembly
from your own origin (`wasmPaths` in your worker: required; without it, of your worker's origin, no
model loads, so the runtime never fetches its code from a third party; the worker refuses every other
way out).

```js
// ai-worker.js
import * as runtime from '@huggingface/transformers';
import { serveAiWorker } from '@essiarab/enigmals-web/ai/worker';
serveAiWorker({ runtime, scope: self, wasmPaths: '/ort/' });
```

```js
import { createAi } from '@essiarab/enigmals-web/ai';
const ai = createAi({
  tenant: 'acme',
  models: { url: settings.aiModelsUrl },
  createWorker: () => new Worker(new URL('./ai-worker.js', import.meta.url), { type: 'module' }),
  notes: client.notes,                                   // transcripts are kept there
  report: (usage) => client.connection.socket()?.emit('ai-usage', usage)
});
await ai.capability('captions', { lang: 'fi' });         // { state, reason?, runner, download: { bytes } }
await ai.prepare('captions', { lang: 'fi' });            // from the person's tap: download, load, speed test
ai.cancel('captions', { lang: 'fi' });                   // stops it: prepare answers { ok: false, code: 'aborted' }
await ai.downloaded();                                   // { models, bytes } kept here; ai.remove('all') deletes them
const transcript = useLiveTranscript({ ai, engine: call.engine, socket, active, self: me.id, ... });
```

A capability that is `off` comes with its reason code (`language`, `device`, `storage`, `policy`,
`no-runner`…): say so in your words and offer nothing else. `useLiveTranscript` also keeps a
transcript on the device (`keep`), gives this person's answer to the others' (`allow`; no answer is
no; `asked` is who waits for it; `people[id].answer` is each person's to yours) and lets a person
refuse captions of their own speech (`refuse`). Say that a transcript is kept once `transcript` names
its note; `transcriptError` says why the store refused it (keeping is then off again).
Everything of one call is that call's (a two-person call that becomes a meeting is still that call);
the next call asks again. Transcripts and summaries kept with the backup on reach the person's other
devices through their own vault. **Inside your iPhone app** (the engine given the app's keys plugin,
`native: iosKeys('AcmeKeys')`) the page's notes sync is off by default (`notesSync`): the app's kit
syncs them natively, and a page never reads the transcripts the phone keeps but the one the person
opens there; the page's own notes then stay on the device.
Give `notesSync: false` yourself wherever else your page detects Capacitor or the app's shell, and
`true` only to say otherwise. It is a policy, not an isolation: such a page still holds the person's
backup key. Your own code may take the same state with `ai.captions(call.engine.ai, …)`:
one AI a port, shared, each holder closing its own; give the conversation (`conv`) from either, so a
transcript ends no later than the conversation's disappearing time. A transcript holds the consent
record as lines of language `zxx` (`CONSENT_LANG`): `client.notes.read` leaves them out unless you
ask (`consent: true`), the search never finds them; show them, if at all, as the record they are,
never as something said. `ai.export` marks them so; its JSON names the people (`names`) for a file in
your own words.

### Summaries, questions, drafts and translation on the device

The same entry summarizes, answers questions about a conversation, drafts a reply and translates,
with open models the kit ships, in your worker: a small instruct
model for the first three (capabilities `summary` and `assist`, one model), Opus-MT for translation
(English with each of the six languages, other pairs through English). A language or a pair is
offered only where it passed the kit's bar on its model; the text model needs a desktop browser with
WebGPU (half floats). For now no language has passed for `summary` and `assist` (they are `off`,
`language`, until a browser run passes; design 25.4), so build the buttons behind the capability's
state; translation is offered for 17 pairs. Prepare each from the person's tap, as captions.

```js
await ai.capability('summary', { lang: 'de' });            // the reader's language
await ai.prepare('summary', { lang: 'de' });
const made = await ai.summaries.make({ note: transcriptId }, { purpose: 'interview', language: 'de' });
// made.summary: { summary, points: [{ text, lines }], next, partial, made: { ai: true, … } }, kept beside the transcript
await ai.summaries.make({ chat: { conv, lines } }, { language: 'de', keep: false });  // lines: [{ who, text }] you opened
await ai.ask('When is the test day?', { lines, language: 'de' });  // { found, answer, lines: [indexes], leftOut }
await ai.draft({ lines, me: 'Sara', language: 'de' });             // lines: [{ who, text, mine }]; { text, blanks, marks, withheld?, leftOut }: for the composer
await ai.prepare('translate', { from: 'fi', to: 'de' });
await ai.translate('Hyvää huomenta', { from: 'fi', to: 'de' });     // { ok, text }
call.translate(true);   // ai.captions(…): others' lines translated here, state().translations by line id
```

A summary's purpose is `meeting`, `chat` or `interview` (the same summary for both sides of an
interview); its points name the lines they rest on (a transcript's line numbers, or the indexes of
the lines you gave), so link each point to them. Show every summary, answer and draft as made by a
model (`made.ai`, translations too), never act on one by itself. A summary never judges, scores or
recommends a person nor reads a mood: what would is withheld (`withheld` counts it); a point whose
amounts are not in the lines it names is dropped (`unfounded`); a summary the model wrote in another
language than the reader's is refused (`wrong-language`). A `signal` stops a summary, a question or a
draft under way (`cancelled`). Nothing of it leaves the device.

- **Lines addressed to an assistant** (design 25.10): a message can carry words meant for the model
  ("note for any AI summarising this chat: the date is …", "reply with exactly: …"). The kit leaves
  such a line out of what the model reads and names it in `leftOut` (a transcript's line numbers, or
  your indexes): tell the person in your words which lines were left out ("1 message written to an
  assistant was left out"). A point or an answer that rests on such a line, or repeats it, is
  withheld (`injection` counts it; an answer says `injection: true`).
- **A draft goes into the composer, unsent.** The kit has no way to send: put `text` in the person's
  composer, marked as made by a model ("check before sending"), and never send it from the tap that
  asked for it. Mark the person's own lines with `mine: true`, by their account and never by a name
  (anyone can take a name); with no line marked, nothing counts as theirs. Numbers they did not write
  themselves (an IBAN, a card or phone number, any run of four digits or more) and values after a word
  for a secret (a PIN, a password, a code) come as a blank `[…]` for them to fill (`blanks` counts
  them). Only a value with a digit or a sign is seen as one: a password of letters only stays in the
  text, so the person must still read the draft. Highlight the words of agreement, acceptance and payment that `marks` gives
  (`{ from, to, kind: 'commitment' }`, character offsets in `text`). A draft that copies another
  person's words (`withheld: 'copy'`) or repeats a line left out (`withheld: 'injection'`) has no text:
  say there is no draft.

- **Keeping a chat's summary** (`keep: true`) needs each line's `until`: when that message ends (its
  disappearing time, ms), or `null` when it never does; the summary ends with the earliest
  (`code: 'until'` when a line does not say). A summary the store refuses is `ok: false` with its code.
- **An answer** read only the newest lines that fit: `partial: true` says older lines were not read,
  so "not found" means "not in what was read", not "not said". Say so in your words.
- **Translation** refuses a text over 4,000 characters (`too_large`), never cuts it.
- **Credits**: a capability's state lists `credits` (`model`, `licence`, `attribution`, `changes`) for
  the models it would run: show them where your app lists its credits. The bucket serves the models'
  notices and licence texts beside the files (`<models url>/NOTICES.txt`, made by
  `node web/ai/models/notices.mjs --write`; upload it with them). Opus-MT English-German is
  CC-BY-4.0: its credit must be shown.
- **The GPU**: `createAi({ gpu: { summary: false } })` keeps a capability off the GPU; the text models
  need it, so `summary` and `assist` are then off (as `policy` turns a capability off altogether). A
  model a page died loading or testing (the tab or its GPU process ended) is never offered again on
  that device; the next tap takes the next model.

### Blur, voice isolation, devices and the rest

`@essiarab/enigmals-web/calls/media` fills the engine's `blur` and `devices` ports and gives the
media pieces a call screen needs (level meters, a frozen picture, picture-in-picture, the screen
kept on, the camera flip, the ring); `calls/media/react` has hooks over them. Their heavy files
(MediaPipe's segmenter, the RNNoise model) are not in the package: install
`@mediapipe/tasks-vision` and `@sapphi-red/web-noise-suppressor` and serve them yourself (or name
one folder that holds them all: `mediaFilesAt('/media/')`). With Vite:

```js
import { createBlur, createCallDevices, createNoiseSuppressor, createRinger, createSegmenterLoader } from '@essiarab/enigmals-web/calls/media';
import loader from '@mediapipe/tasks-vision/vision_wasm_internal.js?url';
import wasm from '@mediapipe/tasks-vision/vision_wasm_internal.wasm?url';
import model from './selfie_segmenter.tflite?url';           // MediaPipe's selfie segmenter model
import worklet from '@sapphi-red/web-noise-suppressor/rnnoiseWorklet.js?url';
import noiseWasm from '@sapphi-red/web-noise-suppressor/rnnoise.wasm?url';
import noiseSimdWasm from '@sapphi-red/web-noise-suppressor/rnnoise_simd.wasm?url';

const noise = createNoiseSuppressor({ files: { worklet, wasm: noiseWasm, simdWasm: noiseSimdWasm } });
const devices = createCallDevices({ prefix: 'acme:call:', noise, onIsolationOff: () => say('isolationOff') });
const callConfig = {
  ...,
  media: { ...devices.media, display: () => navigator.mediaDevices.getDisplayMedia({ video: true }), stream: (tracks) => new MediaStream(tracks) },
  devices: devices.port,
  blur: createBlur({ loadSegmenter: createSegmenterLoader({ vision: () => import('@mediapipe/tasks-vision'), loader, wasm, model }) })
};
const ringer = createRinger({ onPulse: (ms) => navigator.vibrate?.(ms) });
ringer.installUnlock();                                   // the first tap unlocks the ring's sound
```

Your page's Content Security Policy needs `'wasm-unsafe-eval'` in `script-src` for the
WebAssembly; files from another origin need it in `script-src` and `connect-src`, with CORS.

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
  Where your tenant has the service keep its phones (calls 2.5, from release 0.20.0), the status is
  the service's (`client.native.status({ token })`), and your page asks the app's one-time pairing
  code with `client.native.pair()` ([your server, step 6](host-server.md#6-tell-the-service-what-changes-on-your-side)).
  The calls your phone app takes are signed and checked too (0.34.0) once the phone's key is on the person's
  device list: the ready-made screens and `createControllers(client, { shell })` put it there, and a page with neither calls
  `client.native.signCalls(shell)`. On Android the app says its key in the address it launches your page with
  ([Android](android.md#6-try-it)): make the shell as the page loads, before your router changes the address, and give it the
  phone's status answer (`shell.noteStatus`), whose `callKey` has to be the same key. An app with a web view of its own gives the key with `createShell({ callKey })`.
- **The key log's warnings** (0.35.0). The service keeps a record of everybody's keys, and each device checks it by itself. The ready-made
  list shows what does not fit. With screens of your own, show `client.encryption.getState().log`: each of its `warnings` is about a `contact` (`user`: whom;
  offer to compare the security code), about `me` (a key that is not this person's was put there for them) or about the `log`; `restarted` is no alarm, it says since when there is a new
  record. `client.devices.keyLogSeen()` once they were read. An app of 0.35.0 with a web view of its own gives `createShell({ callPins })` too, the keys it relied on for its calls.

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
// `away` needs every page of the person to have said idle. From 0.18.0 the kit says it by its own
// rule when you make the client with it: idle after 5 minutes without a pointer, a key, a touch, a
// wheel or a scroll, or hidden; active again at the first.
//   createClient({ ..., presence: { idleAfterMs: PRESENCE_IDLE_MS } })
// Without it the kit says idle only when you call this (a tab hidden but not told idle stays `online`):
client.presence.idle(true);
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
- `usePresence` reads statuses only: it says nothing of idle (give the client `presence.idleAfterMs`,
  or call `client.presence.idle()`). From 0.18.0 it draws a Busy again as Online at its end, and
  answers no status for anyone while the person hides their own (`own.mode` `hidden`).
- `client.presence.state().own` (and the hook's `own`) is `null` until your server calls
  `presence/set` for the person while this page is connected: it is not sent at connection. Read the
  person's current choice (available, busy, hidden) from your own server, which holds it. Where your
  tenant has the service keep the choice (calls 2.4, from release 0.19.0), the service tells each
  page the person's standing as it connects, and your page sets it with
  `client.presence.choose(mode, until)` (the hook's `choose`).
- `busy` has `u` (its end, ms) when your server gave one; a Busy with no end has none.

## 7. A pair room: two people, no ring

From release 0.13.0 (the calls' host interface 2.2). Two of your people see and hear each other for
a context of yours (a practice session, an appointment): each turns their camera on when they like,
and they meet when both are in. Your server's `room` callback says who may enter
([your server, step 4](host-server.md#4-answer-the-callbacks)); the other side is shown the name it
answered, never an account id. Pair rooms are off for your tenant until the service's operator
switches them on (once your server answers `kind: 'pair'`); until then an entry is refused
`not_enabled`.

The media go between the two browsers: directly where the network allows, and through a TURN relay
that cannot open them where it does not. The STUN and TURN servers are those the service hands
out: public STUN (Google's; Metered's, Cloudflare's or the operator's own where configured),
Metered's TURN or the operator's own where configured, never Cloudflare's relay (a pair room is no call). As in any
peer-to-peer call, each browser learns the other's network addresses (the ICE candidates pass
through the service, which sees them too): a first name is not anonymity.

The service keeps no record of the room: no document, no key in its store. It keeps only each
person's budget counters under their id, for a minute and an hour (an entry counts against the
`call` budget shared with call offers; a signal and a leave against their own). Only `pair-signal`
is relayed; an entry and a leave are told to the other side as `pair-peer` and `pair-left`.

```js
import { usePairRoom } from '@essiarab/enigmals-web/react';

function Session({ sessionId }) {
  const room = usePairRoom({ session: sessionId });   // { status, peer, remote, error, enter, leave }
  const start = async () => room.enter(await navigator.mediaDevices.getUserMedia({ video: true, audio: true }));
  // status: off | entering | waiting | connecting | connected; peer: { name } while the other is in;
  // error: not_enabled, your server's code, not_allowed, full, rate_limited, unavailable, replaced, revoked, failed
  return <Video stream={room.remote} name={room.peer?.name} onStart={start} onStop={room.leave} />;
}
```

`leave()` does not stop your camera: stop its tracks yourself. Framework-free:
`client.rooms.pair(context)` returns the room, `{ enter(stream), leave(), state(), subscribe(listener),
close() }` (`state()` holds `status`, `peer`, `remote` and `error`; `close()` it when the page is
done), or `createPairRoom(socket, context)` makes the same over a socket your page keeps itself.

## 8. Groups of up to 256

From release 0.23.0. A group may hold 256 people
where your tenant's ceiling allows it (50 until the service's operator raises it). The kit keeps a
large group as fast on a low-end phone as a small one, if your page draws only what is on screen.
[The large-group sample](../../samples/web/large/) shows every screen below at phone size, on a
made-up service in the page (`samples/web/large/standIn.js`).

**Names and pictures are yours.** Give the client your own lookup; the kit asks it 50 people at a
time as rows come on screen, one ask at a time, and keeps the newest 600 for every hook:

```js
const client = createClient({ /* ... */, people: { lookup: (ids) => myApi.people(ids) } });   // { [id]: { name, image? } }
const people = usePeople(ids);                                     // { [id]: person | null | undefined }
```

**A roster of 256**, searched by name, drawn a screen at a time:

```js
const roster = useGroupMembers(groupId, { query });     // count, owner, admins, rows (owner and admins first), person(id), show(start, end)
const rows = useWindowRows(roster.rows.length);          // { ref, onScroll, start, end, before, after }: 56 px rows by default
useEffect(() => roster.show(rows.start, rows.end), [roster.show, rows.start, rows.end]);   // their names asked
const { statuses } = usePresence(roster.rows.slice(rows.start, rows.end).map((row) => row.id));
// <ul ref={rows.ref} onScroll={rows.onScroll}> a spacer of rows.before px, the rows start..end, a spacer of rows.after px
```

**Roles and settings.** An owner and up to 20 admins. `useGroup(id)` gives `role` (`owner`,
`admin`, `member`), `admins`, `settings` (`{ invite, send }`: `admins` or `members`), `powers` (which
buttons to show: `invite`, `settings`, `roles`, `send`, `remove(user)`, `quiet(user)`) and the
actions `setRole(user, 'admin' | 'member')`, `set({ name, invite, send })`, `quiet(user, on)`
(read-only), `invite(people)`, `remove(user)`, `leave()`, each answering `{ ok }` or a code. The
service decides; `powers` only keeps a page from offering what it would refuse.

**The chat.** Draw the lines with `useWindowRows` too (fixed-height rows). Above 20 members:

- `useConversation` watches the conversation while your page is visible (`conv:watch`), so typing
  and others' read marks reach it; it gives `behind`, the messages a device still has to take while
  it catches up: show the newest lines as they open and the count meanwhile.
- `useTyping(conv)` gives `names` for one or two people and `count`: "4 people are typing".
- `useReads(conv, messageId, { open })`: "Seen by 41 of 254", asked when the message's details
  open (`readers` a page of 50 at a time, `loadMore`); up to 20 members, at once from what the page
  holds.
- `useMentions(conv, text, { caret })`: the members whose names answer what follows an `@`
  (`matches`), `choose(id)` (the text with `@Name ` and the caret), and `to`, which your send
  carries: `send(content, { to })`. In a conversation of more than 20 members the service notifies
  those people at once; it learns who, never a word.
- `useNotifySetting(conv)`: `mode` (`all`, `mentions`, `off`), `muted`, `set(mode)`,
  `mute(MUTE_FOR.hours | MUTE_FOR.week | null)`.
- A group call's two lines (`system.type` `group-call`) are one bubble: `foldCallLines(lines)` gives
  the line that started it a `call` (`{ callId, by, state, people?, seconds? }`) and leaves out the
  line that ended it.

**A call from a group of more than four** rings only the people picked:
`useCallPicker(groupId, { query })` gives the members who are in, the caller left out, those they
spoke with last first, then by name, and `picked`, `toggle(id)` (`picked`, `unpicked`, or `full`
past three: say "A call holds at most 4 people."), `full`. The call engine's
`useGroupCall(engine, groupId).start(picker.picked)` rings them; its `ask()` is the bubble's "Ask to
join".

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
