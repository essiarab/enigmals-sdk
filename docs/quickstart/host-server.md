# Quick start: your server

Your app's server does four things for EnigmaLS: it signs a **call token** for each signed-in
person, answers the service's **callbacks**, tells the service when something changes on your side
(**host API**), and reads the service's **events**. This page takes you through each with the host
kit, `@essiarab/enigmals-host`. The sample app's server does all of it in about 250 lines without a
framework: [`samples/host/server.js`](../../samples/host/server.js).

## 1. Your tenant

The service knows your app as a **tenant**. Whoever runs the service (its operator) adds it to the
service's settings; you agree on:

| Setting | What | Example |
| :--- | :--- | :--- |
| `CALLS_TENANTS`, `MESSAGING_TENANTS` | your tenant id among the others (messaging only if you use it) | `acme` |
| `CALLS_TENANT_<ID>_NAME` | your app's name, as push notifications show it | `Acme` |
| `_SECRET` | a shared secret of 32 characters or more, your app's own (never your session secret) | from your secret store |
| `_HOST` | your **door**: your server's internal address, where the service asks your callbacks | `http://acme-backend:3000` |
| `_ORIGINS` | the origins your pages are served from: the service takes a person's token only from these | `https://acme.example.test` |
| `_LANGUAGES` | the languages your people use, the first the default | `en,fr` |
| `_NOTICES` | the codes of your own word to your pages (`host-notice`, step 6), none by default; never the name of an event of the protocol | `transcript-available` |
| `_APPS`, `_SIGNING_PREFIX` | your phone apps and their push credentials, later ([Android](android.md), [iPhone](iphone.md)) | |

Where a deployment keeps its tenants in its registry (`CALLS_TENANTS_SOURCE=db`), these are the
fields of your tenant instead, and your admins set its origins, its phone apps and their push
credentials themselves in the tenants' console; the door's address and the signing prefix stay the
operator's.

Keep the secret where your other secrets are; your server reads it from its environment.

## 2. Install the host kit

The kits are open source under the Apache-2.0 licence and on the public npm registry: no token and
no `.npmrc` entry are needed.

```sh
npm install @essiarab/enigmals-host@<version>
```

It is CommonJS for Node.js 22 or later, with type declarations, and depends only on `zod` and
`jsonwebtoken`. Take the same version as the service and the web kit
([versions.md](../reference/versions.md)).

## 3. Sign a call token for each person

Wherever you give a person a session (sign-in, refresh), also sign a call token and hand it to your
page. The page gives it to the web kit, which sends it to the service only.

```js
const { signCallToken } = require('@essiarab/enigmals-host/calls/tokens');

const tenant = { id: 'acme', secret: process.env.ENIGMALS_TENANT_SECRET };

app.get('/api/enigmals/token', requireSignIn, (req, res) => {
  res.json({
    token: signCallToken(tenant, { user: req.user.enigmalsId, sid: req.session.id }),
    service: { url: process.env.ENIGMALS_URL, tenant: tenant.id }
  });
});
```

A call token lives an hour at most: give a new one when your session refreshes (the web kit asks
through its `auth.refresh`). `user` is the person's id as the service knows them: your own, opaque
to the service (protocol 2): 1 to 64 of `A-Z a-z 0-9 _ -`, never starting with `guest_` (the
service's call link guests). A UUID, a number or your database's id fit; an e-mail address does not
(an id stands in every log line and key: never personal data). `sid` names the session, so that
`sessions/end` (step 6) can close its sockets: the service and the person's page read it, so give an
id that is no credential (never the value of a session cookie or an access token).

## 4. Answer the callbacks

The service asks your door `POST /internal/call-host/v2/<name>` (calls) and
`POST /internal/msg-host/v2/<name>` (messaging), the calls' host interface
<!-- version: calls -->2.9<!-- /version --> and messaging's <!-- version: messaging -->2.11<!-- /version -->:
JSON both ways, `v: 2` in every message, with its host token. Serve these on your internal network only, check the token on
each request, and answer within 2 seconds.

```js
const express = require('express');
const { verifyHostToken } = require('@essiarab/enigmals-host/calls/tokens');

const tenants = { get: (id) => (id === tenant.id ? tenant : null) };
const door = express.Router();
door.use(express.json({ limit: '256kb' }));
door.use((req, res, next) => {
  const token = String(req.headers.authorization || '').replace(/^Bearer /, '');
  return verifyHostToken(tenants, token) ? next() : res.status(401).json({ msg: 'not the service' });
});

// May this person call these people, and who are they?
door.post('/call-host/v2/authorize', async (req, res) => {
  const { from, to, context } = req.body;   // context: what the caller's page sent, yours to check
  const caller = await people.find(from);
  res.json({
    v: 2,
    from: { id: from, name: caller ? caller.name : 'Guest', img: caller?.photoUrl ?? null, lang: caller?.lang ?? 'en', device: null },
    to: await Promise.all(to.map(async (id) => {
      const callee = await people.find(id);
      if (!callee || !(await mayCall(from, id))) return { id, allow: false };   // nothing more, whatever the reason
      // path, peerPath: your own locators (a path of your site, a deep link...), handed to the apps unchanged; or null
      return { id, allow: true, name: callee.name, img: callee.photoUrl ?? null, lang: callee.lang, path: `/chat/${from}`, peerPath: `/chat/${id}`, devices: [] };
    })),
    context: await checkedContext(from, to, context),   // your own flat object of strings, or null: kept with the call
    // relayLimit: { warnS, limitS } of relayed time, or null; a person may be relayExempt: true (the
    // limit holds while nobody in the call is). notices: the codes of the standing notices you may
    // turn on in this call (the protocol words 'assistant'; give `text` for any other)
    policy: { relay: true, relayLimit: null, keepCaptions: false, serverCaptions: true, translate: false }
  });
});

// Names, pictures and languages of these people (an id you do not know is left out)
door.post('/call-host/v2/people', async (req, res) => {
  const found = await people.findMany(req.body.ids);
  res.json({ v: 2, people: found.map((p) => ({ id: p.id, name: p.name, img: p.photoUrl ?? null, lang: p.lang })) });
});

// Whose phone is this push token? None: a 404
door.post('/call-host/v2/device', (req, res) => res.status(404).end());

// A caption line in another language: none here, the original stands
door.post('/call-host/v2/translate', (req, res) => res.json({ v: 2 }));

// Presence (optional, 2.1): this viewer's own standing, and which of `ids` they may see. Leave it
// out (a 404) and presence is off for your people. Those left out of `see` read offline to the
// viewer, exactly as a person who hides does. Where your tenant's record has the service keep the
// person's choice (2.4, `registry presence <id> choice service`), answer `see` alone, and a `mode`
// only to overrule it (an account you shut out: `hidden`); pages then choose with `presence.choose`
door.post('/call-host/v2/presence', async (req, res) => {
  const { user, ids } = req.body;
  const me = await people.find(user);
  const mode = !me || me.hidesStatus ? 'hidden' : me.busyUntil > Date.now() ? 'busy' : 'available';
  const see = [];
  for (const id of ids) if (await mayCall(user, id)) see.push(id);
  res.json({ v: 2, mode, until: mode === 'busy' ? me.busyUntil : null, see });
});

// A pair room (optional, 2.2): two of your people see each other for a context of yours (a
// session, an appointment), nothing rings. Asked at each entry with your context, once the service's
// operator has switched pair rooms on for your tenant; name the person as the other side sees them.
// Refuse a kind you do not know. Leave `room` out (a 404) and no room of yours opens
door.post('/call-host/v2/room', async (req, res) => {
  const { kind, person, context } = req.body;
  if (kind !== 'pair') return res.json({ v: 2, allow: false });   // HD and link rooms: your rules, ../reference/call-host.md#callback-room
  const session = await sessions.find(context.session);
  if (!session || !session.people.includes(person)) return res.json({ v: 2, allow: false });
  const me = await people.find(person);
  res.json({ v: 2, allow: true, person: { id: person, name: me.firstName, img: null, lang: me.lang, role: 'member' } });
});

app.use('/internal', door);
```

**Or let the host kit hold the door's plumbing** (from 0.16.0): `createDoor` of
`@essiarab/enigmals-host/door` checks the host token for your tenant, refuses a callback you do not
answer (404), holds the request and your answer to the contract, turns an answer of none into the
404 the contract asks for (`device`, `members`, `presence`), logs an answer that failed or fell
outside the contract, and gives each area's bodies. You write only the answers, behind any web
framework:

```js
const { createDoor } = require('@essiarab/enigmals-host/door');

const calls = createDoor({
  area: 'calls',                      // or 'messaging' (converse, notify, group)
  tenants, tenant: tenant.id,         // as above: your tenant's id and secrets
  answers: { authorize, people, device: async ({ token }) => (await phones.find(token)) ?? null },
  logger: console
});

app.post(`${calls.path}:name`, express.json({ limit: '256kb' }), async (req, res) => {
  const { status, body } = await calls.answer(req.params.name, req.headers.authorization, req.body);
  res.status(status).json(body);
});
// A body your parser refused (too large, not JSON): calls.unreadable(tooLarge) says what to answer
```

With messaging, add `converse` (who is in a conversation your app names by its own key; a direct
conversation's `pair` is its two ids as a list, in the order of their bytes) and, if the service
sends your notifications, `notify` (its `url` is your locator, or absent). The sample's are short:
[`samples/host/server.js`](../../samples/host/server.js), `msg-host/converse` and `msg-host/notify`.
Where your tenant has the service keep its group conversations (messaging 2.4, `registry messaging
<id> groups on`), add `group` too: `{ from, action, add, alongside, group? }` answered
`{ v: 2, allow }`, whether `from` may bring `add` in beside `alongside` (your rule: who may reach
whom, a block either way). Your pages then make and answer groups with `client.groups`; you send
your own notification of an invitation on the event `group.changed`, and hand your existing groups
over once with `PUT groups` (a dry run of your own first).
Every field: [call-host.md](../reference/call-host.md#callbacks),
[messaging-host.md](../reference/messaging-host.md#callbacks).

**Your phones' rows** (from 0.18.0): what a phone's row must hold byte for byte as the service reads
it is in `@essiarab/enigmals-host/calls/devices`. `normalizeCallKey(callKey)` keeps the call key the
app paired with as the service checks it (standard base64 of a P-256 key, whatever alphabet the app
sent; `null` for anything else); `deviceTag(stableKey, deviceId)` is the tag your page and the
service name the phone by; `PROTOCOL` and `MIN_PROTOCOL` are the call protocol a phone's app speaks
and the oldest the service takes; `REQUIRED`, `CHECK_ITEMS` and `checklistOf(items)` are the call
checklist as the web kit names it; `blocked(device)`, `capable(device)` and `outdated(device)` say
whether a phone lacks a required item, takes calls natively now (its `native`, before your own
rollout rule), or needs an update to again.

## 5. Check your door

Run [the host check](../reference/host-check.md) against your server. It asks every case of the
contract as the service would, and checks your lock:

```sh
ENIGMALS_TENANT_SECRET=<your test secret> npx enigmals-host-check --url http://localhost:3000 --tenant acme
```

Put it in your CI with your own cases of your test people (`--cases`): then a change on your side
that breaks the contract fails before it ships.

For your server's own tests, the host kit stands in for the service (`testing`, from 0.18.0):
`startFakeService({ tenant, secret, tell })` serves the calls', messaging's and the key directory's
host APIs on 127.0.0.1, holds every request and answer to the contracts, and keeps conversations as
the service does (rosters, read positions, unread counts, system lines once by their `clientId`);
`fakeStream({ tenant, secret })` is the events' streams in memory, its `client` read by the kit's
readers and its `tell(type, data)` writing an event as the service writes it:

```js
const { startFakeService, fakeStream } = require('@essiarab/enigmals-host/testing');

const stream = fakeStream({ tenant: 'acme', secret });
const service = await startFakeService({ tenant: 'acme', secret, tell: stream.tell });
// point your clients at service.url; service.answer('calls', 'push/send', () => ({ error: 'too-many' }))
// answers a call otherwise; service.asked lists what your server asked; service.reset() between tests
await stream.tell('call.missed', { callId: 'c-1', from: 'emp_Ana-01', to: '1042', context: null });
```

## 6. Tell the service what changes on your side

When a person signs out, is suspended or deleted, or two people may no longer reach each other,
tell the service with its host API, signed with an admin token:

The host kit's client (`calls/client`, from 0.16.0) checks each request against the contract before
it goes, puts it where the call takes it (a `GET`'s fields in the query, the person of
`users/export` and `users/delete` in the path, any other call's request as JSON), waits 5 seconds,
and tries once more after a connection error, never after a time-out (a call is applied on every
copy of the service before it answers). A refusal rejects with its HTTP `status`, and `refusal`, the
contract's word, when it gives one:

```js
const { createApiClient } = require('@essiarab/enigmals-host/calls/client');
const { signAdminToken } = require('@essiarab/enigmals-host/calls/tokens');

const calls = createApiClient({ url: process.env.ENIGMALS_INTERNAL_URL, token: () => signAdminToken(tenant) });

await calls.ask('sessions/end', { v: 2, user, sid });   // a sign-out: that session's sockets close
await calls.ask('users/shut', { v: 2, user });          // a suspension: their call ends, their phones are forgotten
await calls.ask('pairs/revoke', { v: 2, a, b, rooms: true }); // a block: a call between the two stops, each out of the other's rooms
// A standing notice a call screen must show, while the two are in a call whose policy lists it;
// without `call`, your own word to the person's pages (host-notice, for a code of your tenant's list)
await calls.ask('notices', { v: 2, user, code: 'assistant', call: { with: other, on: true } });
```

What must reach the service even when it is away for a while (a deletion, a block), write to an
outbox (`outbox`, from 0.16.0): the command is kept in your own database, through a port of four
functions, and carried out by the processes that talk to the service, tried again with a back-off
up to an hour. A refusal is dropped and told to you; a call the service does not know yet (a
release behind, mid-deploy) waits up to two hours:

```js
const { createOutbox } = require('@essiarab/enigmals-host/outbox');

const outbox = createOutbox({
  store: {   // your database: here a collection of { _id, type, payload, nextAt, leaseUntil, attempts }
    add: (key, command) => commands.updateOne({ _id: key }, { $setOnInsert: command }, { upsert: true }),
    claim: async (at, leaseUntil) => {
      const found = await commands.findOneAndUpdate({ nextAt: { $lte: at }, leaseUntil: { $lte: at } }, { $set: { leaseUntil } }, { sort: { nextAt: 1 }, returnDocument: 'after' });
      return found && { ...found, id: found._id };
    },
    remove: (id) => commands.deleteOne({ _id: id }),
    retry: (id, fields) => commands.updateOne({ _id: id }, { $set: fields })
  },
  handlers: { call: ({ name, request }) => calls.ask(name, request) },
  onDrop: ({ type, name, code, reason }) => audit('enigmals.command_dropped', { type, name, code, reason }),
  logger: console
});
outbox.start();   // in the processes that talk to the service: a drain every 5 seconds
await outbox.send('call', { name: 'users/delete', request: { v: 2, user } }, `delete:${user}`);   // once by its key
```

**Live notices and presence (2.1, from release 0.12.0).** Your backends need no socket server of
their own: your live events go to people's pages as host notices, on the connection the web kit
already holds, and the service works out their statuses once you answer the `presence` callback
(step 4). In the examples below, `askCalls(method, path, body)` stands for your own request to the
host API with an admin token; the host kit's `calls.ask(name, request)` above does the same by the
call's name (`phones/list` for `GET phones`).

```js
// Your own word to many people's pages at once (up to 500): keep `data` to ids, kinds and counts
// (at most 2 KiB, which the service does not read); the page reads the rest from your server.
// `shown`: of them, those with a page on screen, so a push "when away" goes to the others
const { sent, shown } = await askCalls('POST', 'notices', { v: 2, users: team, code: 'board-changed', data: { board: 'b-7' } });
for (const id of team) if (!shown.includes(id)) await pushTo(id);

await askCalls('POST', 'presence/set', { v: 2, user, mode: 'busy', until: Date.now() + 3600e3 });   // the person chose (available, busy until an instant or, with no until, until you set another mode, hidden); kept by the service where it keeps the choice (2.4: your hand-over)
await askCalls('POST', 'presence/refresh', { v: 2, users: [a, b] });   // whom they may see changed (a match, a contact, a block)
const { shown: onScreen, connected } = await askCalls('POST', 'presence/shown', { v: 2, users: [user] });   // before a push with no notice; who has a page at all
const { users: online, pages, pagesOf } = await askCalls('GET', 'presence/online');   // your admin's counts
// The call each person is in now (2.2), from the service's own locks: no copy of yours to keep.
// kind 'pair' is a two-person call (not a pair room), 'meeting' a small meeting, 'room' an HD room;
// a pair room or a link meeting holds no lock and is not listed
const { calls } = await askCalls('POST', 'calls/of', { v: 2, users: [user] });   // [{ user, kind: 'pair' | 'meeting' | 'room', call, with, answered }]
// Your own notifications (2.3), in your words and each person's language, delivered by the service to
// the browsers and phone apps the person registered with it (`client.push`): you keep no copy of
// their subscriptions and no sender. A phone's alert is not end to end encrypted: word it apart
// (`phone`), or `phone: false` for none. Nothing is kept; `sent` is the devices that took one
const { sent: took } = await askCalls('POST', 'push/send', { v: 2, people: [
  { user, title: 'New appointment', body: 'Thursday 10:00 with Bo', url: '/agenda/a-17', tag: 'appointment-a-17', phone: { title: 'Acme', body: 'Something new' } }
] });
```

`push/send` (2.3) takes 1 to 100 people a call, each once (`title` up to 120 characters, `body`
400, `url` 1,000, `tag` 64 of `A-Za-z0-9._:-`, `badge`, `urgent` for a minute's life and high
urgency), refuses `503 { error: 'unavailable' }` where your tenant's notifications are off (no VAPID
key on the service) and `429 { error: 'too-many' }` past `CALLS_PUSH_PER_MINUTE` calls a minute (600
by default). Who is told and when stays yours (`presence/shown` first for "only when away"). A
ring's own notification is the service's when your `authorize` answer says `policy.ringPush: true`
(2.3): the caller's name, Answer and Decline, its end and its missed call, in the callee's language,
opening your `path` with `ring=<callId>`; you then send nothing on `ring.started`.

Every code you send must be in your tenant's list of notice codes, which your operator sets (the
tenant's `_NOTICES` setting, or its record in the registry) and the console shows, read-only: at
most 40 codes of `a-z 0-9 -`, none of them a protocol event's name (the service refuses to start on
a `_NOTICES` that breaks this, and the registry refuses such a record). A code not listed is
refused (400). Past `CALLS_NOTICES_PER_MINUTE` calls a minute (1,200 by default) the service answers
`429 { error: 'too-many' }`: a live notice is best effort, so drop it, and let your pages read again
when they reconnect. Your usage (`notices`) counts each person a call names, whether or not they
have a page open.

**Phones kept by the service (2.5).** Where your tenant's record says `phones: 'service'` (your
operator's `registry phones <tenant> service`), the service keeps your people's phones: your page
asks `client.native.pair()` for the app's one-time code (the app pairs at the service by itself, the
kits' default routes), `client.native.status({ token })` whether this phone rings and takes calls,
`client.native.peopleToken(token)` for the notification extension's lookup; your `authorize` answer
may leave `devices` out, and you are never asked `device`. Who is named on a phone's notification
stays your rule: answer `people` with `avatar: true` only for those you would name to the `viewer`
(with their picture, a JPEG, PNG or WebP of at most 48 KB in base64). Hand your rows over first, a
dry run, then for real, and once more after the switch (idempotent: the pairings made in between);
keep your row ids (`id`: the phones' tags and their call logs' Recents handles are made from them):

```js
const rows = myPhones.map((p) => ({ id: p.id, user: p.userId, token: p.token, platform: p.platform, voipToken: p.voipToken, callKey: p.callKey,
  calls: p.calls, missing: p.missing, endpoint: p.endpoint, session: p.session, lookup: p.lookupHash, seenAt: p.lastSeenAt }));
for (let i = 0; i < rows.length; i += 100) console.log(await askCalls('PUT', 'phones', { v: 2, phones: rows.slice(i, i + 100), dryRun: true }));
// ... read the counts (added, updated, unchanged, moved), then the same without dryRun
const { phones } = await askCalls('GET', `phones?user=${encodeURIComponent(user)}`);   // your "your devices" page: no token, no key
```

Until your oldest store build is refused, forward its pairing (its body, at your old route) to
`PUT phones` with the row you would have kept (no `id`), or have your load balancer send that route to
the service's `POST /api/calls/native/pair` once your pages ask the code of the service.

**Quiet hours kept by the service (2.5).** Where your tenant's record turns them on (your operator's
`registry quiet <tenant> on`), the service keeps each person's window (their page's
`client.quiet.set(...)`, or `PUT quiet` from your settings page) and holds what may wait for those
inside it: say `hold: true` on a `push/send` person (never with `urgent`; `about`: the account it is
about, so a block takes it out), and answer `notify` without your own quiet-hours check (`hold: false`
lets one through). When the window ends the service sends one summary (your tenant's name over the
held titles) and tells you `quiet.released`. Your mail stays yours to hold: ask `quiet/of` before
sending it. Hand your people's windows over first, a dry run, then for real (each person once, 100 a
call; the same windows again change nothing):

```js
const people = myWindows.map((w) => ({ user: w.userId, enabled: w.enabled, start: w.start, end: w.end, timeZone: w.timeZone }));
for (let i = 0; i < people.length; i += 100) console.log(await askCalls('PUT', 'quiet', { v: 2, people: people.slice(i, i + 100), dryRun: true }));
// ... read the counts (added, updated, unchanged), then the same without dryRun, then the operator's switch
await askCalls('POST', 'push/send', { v: 2, people: [{ user, title: 'A new follower', body: '...', url: '/people/ana', hold: true, about: ana }] });
const { quiet } = await askCalls('POST', 'quiet/of', { v: 2, users: [user] });   // [{ user, until }] for those inside: hold your mail to `until`
```

Messaging and the key directory have their own calls (a roster change, a system line, a report's
evidence, a person's key reset): [messaging-host.md](../reference/messaging-host.md#the-host-api-your-server-asks-the-service)
(with the host kit's `messaging/client`), [keys-host.md](../reference/keys-host.md) (with its
`keys/client`). Both reject a refusal with its `code`, and a service they could not reach with
`unavailable`.

## 7. Read the events

The service tells you what happened (a missed call, a call ended, a new message's metadata) on one
stream per tenant in its Redis; the operator gives your server a login. Handle each event once, by
its id, and ignore types you do not know:

- calls: `cs:ev:<tenant>`, read for you by `createReader` of `@essiarab/enigmals-host/calls/reader`
  (from 0.16.0; each entry turned into its event by `fromEntry` of `calls/events`, and an entry
  holding a ring's ticket removed once taken) ([call-host.md](../reference/call-host.md#the-events-the-service-tells-your-server));
- messaging: `cs:msg:<tenant>`, read for you by `createReader` of
  `@essiarab/enigmals-host/messaging/reader` ([messaging-host.md](../reference/messaging-host.md#the-events-the-service-tells-your-server)).

Both readers take the same options: a connected Redis client of their own (any client with the
`xReadGroup`, `xAck`, `xAutoClaim` family, as node-redis names them; the kit has no Redis client of
its own), your tenant, its secrets, your handler, the group and this process's consumer name:

```js
const { createReader } = require('@essiarab/enigmals-host/calls/reader');
const { secretsOf } = require('@essiarab/enigmals-host/calls/tokens');

const client = redis.duplicate();   // the reader's own connection: a blocked read holds it
await client.connect();
const reader = createReader({
  client,
  tenant: tenant.id, secrets: () => secretsOf(tenant),
  take: (event) => handle(event),   // idempotent by event.id
  group: 'acme-backends', consumer: `backend-${os.hostname()}-${process.pid}`, logger: console
});
await reader.start();
setInterval(reader.tick, 60 * 1000);   // what a stopped process left pending, and its gone consumers
// at shutdown: await reader.stop(() => client.destroy())
```

**Or let the host kit hold the rest** (from 0.18.0): `createHostEvents` of
`@essiarab/enigmals-host/events` is the handler table between a reader and your code (each event
checked against its area's contract, taken once by its id in your store or this process's memory,
handed to each handler of its type; a handler that throws is logged and the next still runs), and
`startReader` of `@essiarab/enigmals-host/readers` starts an area's reader on its own connection,
ticks it every minute and stops it once:

```js
const { createHostEvents } = require('@essiarab/enigmals-host/events');
const { startReader, consumerName } = require('@essiarab/enigmals-host/readers');
const { checkEvent } = require('@essiarab/enigmals-host/calls/contract');

const events = createHostEvents({
  checkEvent, label: 'calls', logger: console,
  // taken once: true when the key was not there (Redis: SET key 1 NX EX ttlS); null: this process's memory
  store: { setOnce: async (key, ttlS) => (await redis.set(key, '1', { NX: true, EX: ttlS })) === 'OK' }
});
events.on('call.missed', async (data, event) => { /* your missed call's line, your push */ });

const reader = await startReader({
  area: 'calls',                                     // or 'messaging', with messaging/contract's checkEvent
  connect: async () => { const c = redis.duplicate(); c.on('error', console.warn); await c.connect(); return c; },
  tenant: tenant.id, secrets: () => secretsOf(tenant),
  take: (event) => events.take(event),
  group: 'acme-backends', consumer: consumerName('backend'), logger: console
});   // null where it did not start (logged)
// at shutdown: await reader?.stop()
```

## Next

- [Your pages](web.md): the web kit, with the call token from step 3.
- [Android](android.md) and [iPhone](iphone.md): calls that ring a phone like a phone call.
- [The developer's guide](../guide.md): how the parts fit, with the sample app.
