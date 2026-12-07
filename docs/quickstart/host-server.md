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
(an id stands in every log line and key: never personal data).

## 4. Answer the callbacks

The service asks your door `POST /internal/call-host/v2/<name>` (calls) and
`POST /internal/msg-host/v2/<name>` (messaging), the host interfaces 2.0: JSON both ways, `v: 2` in
every message, with its host token. Serve these on your internal network only, check the token on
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

app.use('/internal', door);
```

With messaging, add `converse` (who is in a conversation your app names by its own key; a direct
conversation's `pair` is its two ids as a list, in the order of their bytes) and, if the service
sends your notifications, `notify` (its `url` is your locator, or absent). The sample's are short:
[`samples/host/server.js`](../../samples/host/server.js), `msg-host/converse` and `msg-host/notify`.
Every field: [call-host.md](../reference/call-host.md#callbacks),
[messaging-host.md](../reference/messaging-host.md#callbacks).

## 5. Check your door

Run [the host check](../reference/host-check.md) against your server. It asks every case of the
contract as the service would, and checks your lock:

```sh
ENIGMALS_TENANT_SECRET=<your test secret> npx enigmals-host-check --url http://localhost:3000 --tenant acme --interface 2
```

Put it in your CI with your own cases of your test people (`--cases`): then a change on your side
that breaks the contract fails before it ships.

## 6. Tell the service what changes on your side

When a person signs out, is suspended or deleted, or two people may no longer reach each other,
tell the service with its host API, signed with an admin token:

```js
const { signAdminToken } = require('@essiarab/enigmals-host/calls/tokens');

async function askCalls(method, path, body) {
  const response = await fetch(`${process.env.ENIGMALS_INTERNAL_URL}/internal/call/v2/${path}`, {
    method,
    headers: { authorization: `Bearer ${signAdminToken(tenant)}`, 'content-type': 'application/json' },
    body: body && JSON.stringify(body),
    signal: AbortSignal.timeout(5000)
  });
  if (!response.ok) throw new Error(`EnigmaLS ${path}: HTTP ${response.status}`);
  return response.json();
}

await askCalls('POST', 'sessions/end', { v: 2, user, sid });   // a sign-out: that session's sockets close
await askCalls('POST', 'users/shut', { v: 2, user });          // a suspension: their call ends, their phones are forgotten
await askCalls('POST', 'pairs/revoke', { v: 2, a, b });        // a block: a call between the two stops
// A standing notice a call screen must show, while the two are in a call whose policy lists it;
// without `call`, your own word to the person's pages (host-notice, for a code of your tenant's list)
await askCalls('POST', 'notices', { v: 2, user, code: 'assistant', call: { with: other, on: true } });
```

Messaging and the key directory have their own calls (a roster change, a system line, a report's
evidence, a person's key reset): [messaging-host.md](../reference/messaging-host.md#the-host-api-your-server-asks-the-service)
(with the host kit's `messaging/client`), [keys-host.md](../reference/keys-host.md).

## 7. Read the events

The service tells you what happened (a missed call, a call ended, a new message's metadata) on one
stream per tenant in its Redis; the operator gives your server a login. Handle each event once, by
its id, and ignore types you do not know:

- calls: `cs:ev:<tenant>`, each entry turned into its event by `fromEntry(id, fields, secrets)` of
  `@essiarab/enigmals-host/calls/events` ([call-host.md](../reference/call-host.md#the-events-the-service-tells-your-server));
- messaging: `cs:msg:<tenant>`, read for you by `createReader` of
  `@essiarab/enigmals-host/messaging/reader` ([messaging-host.md](../reference/messaging-host.md#the-events-the-service-tells-your-server)).

## Next

- [Your pages](web.md): the web kit, with the call token from step 3.
- [Android](android.md) and [iPhone](iphone.md): calls that ring a phone like a phone call.
- [The developer's guide](../guide.md): the local stack, to try all of it on one machine.
