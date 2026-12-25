# The host check

The contract's test harness, packaged for your server. It asks your door every case of the host
interfaces' fixtures, exactly as the service would ask it, and tells you which answers are outside
the contract. It speaks the calls' host interface <!-- version: calls -->2.9<!-- /version --> and
messaging's <!-- version: messaging -->2.11<!-- /version -->, and an older minor version for a door that says so (protocol 2): it asks your callbacks at
`/internal/call-host/v2/<name>` and `/internal/msg-host/v2/<name>`, with `v: 2` in every request. Run it in your tests, in your CI and before you go live. It ships in the host kit:

- the command `enigmals-host-check` (`npx enigmals-host-check`);
- the module `@essiarab/enigmals-host/check`, for your own test runner.

## What it checks

For each area you serve (`calls`, `messaging`), up to the version your door speaks within 2.x (a
door of the host interfaces 1.x is checked by the host kit of its own release, 0.9):

| Check | Passes when |
| :--- | :--- |
| Every callback case of the fixtures (`authorize`, `people`, `device`, `translate`, `members`, `room` (a pair room's entry from 2.2), `presence` from 2.1, `converse`, `notify`, `group` from messaging's 2.4) | your door answers within the service's 2 seconds, HTTP 200 (or the 404 that means none for `device`, `members`, `room`, `presence` and `group`), and the answer is inside the contract |
| With `--exact`, the same cases | each answer is also the fixture's own answer (for a test server that has the fixtures' people: below) |
| Your own cases (`--cases`) | the request is inside the contract, and your door's answer has the fields and values your case expects |
| The lock, once an area | your door refuses, with a 401 or a 403: no token, a token under another secret, another tenant's token, an admin token, a person's call token, a token that ended |
| Loose reading, once an area | your door answers a request with a field it does not know, as a newer service may send |

It asks one case at a time, never several at once. It never prints your secret.

## Run it

Your door is the address the service uses for your callbacks (your tenant's `_HOST` setting): your
server's internal address, such as `http://localhost:3000` on your machine. Give the tenant's secret
in the environment, never on the command line:

```sh
ENIGMALS_TENANT_SECRET="$(cat /run/secrets/enigmals-tenant)" \
  npx enigmals-host-check --url http://localhost:3000 --tenant acme
```

<!-- generated: host-check-output -->
```text
host check: http://localhost:3000/, tenant acme, host interface up to 2.11
ok    calls/authorize  authorize-blocked.json  A call to someone who blocked the caller (or whom the caller may not reach): refused, and nothing else said about them
...
FAIL  calls/people  people.json  takes a field it does not know
        answered HTTP 400
79 passed, 1 failed
```
<!-- end generated -->

It exits with 0 when every check passed, 1 when one failed and 2 when the command itself is wrong.

| Option | What |
| :--- | :--- |
| `--url <door>` | your door (required) |
| `--tenant <id>` | your tenant id (required); its secret from `ENIGMALS_TENANT_SECRET` |
| `--areas <list>` | `calls`, `messaging` or both (the default): leave out `messaging` if your app has none |
| `--interface <version>` | the host interface version your door speaks (the newest by default): `2`, `2.0`, ... Cases of later versions are not asked; another major version is refused |
| `--skip <names>` | callbacks your door does not serve, such as `notify` (when the service does not send your notifications) or `room` |
| `--exact` | each answer must be the fixture's (below) |
| `--cases <folder>` | your own cases, one JSON file each (below) |
| `--timeout <ms>` | how long to wait for an answer: 2000 by default, as the service |
| `--json` | the report as JSON, for your CI |

## Shape, exact, and your own cases

**By default** the check asks the fixtures' requests, whose people (Ana, Ben, Cara, ... Fixture,
with ids of every shape: `emp_Ana-01`, a UUID, `1042`, `a`, ...) your server does not have, so it
mostly sees your refusals and your "unknown" answers. That already
proves the shape of every answer and the lock.

**Exact.** A test server that creates the fixtures' people in its own data (the ids, names,
languages and relations the fixtures' titles and notes describe) must give exactly the fixtures'
answers. This is how the first host app's tests hold it to the contract. Run it against such a
server with `--exact`.

**Your own cases** prove the allowed paths with your real data model, without the fixtures' people.
A case is a JSON file:

```json
{
  "area": "calls",
  "name": "authorize",
  "title": "Two colleagues may call each other",
  "request": { "v": 2, "from": "ada", "to": ["ben"], "media": "audio", "context": { "team": "support" } },
  "answer": { "to": [{ "id": "ben", "allow": true }], "context": { "team": "support" } }
}
```

`area` is `calls` or `messaging`, `name` a callback, `request` what the service would send (checked
against the contract first: your ids as you have them, 1 to 64 of `A-Z a-z 0-9 _ -`, never starting
with `guest_`). `answer` is optional: when given, it is compared on the fields it has
(at every depth; a list must have as many items), so you write only what matters. Put your test
people in your test database, then:

```sh
npx enigmals-host-check --url http://localhost:3000 --tenant acme --cases test/enigmals-cases
```

## In your own tests

The module gives the same checks, and the fixtures for unit tests of your handlers:

```js
const { checkDoor, cases, sameAnswer } = require('@essiarab/enigmals-host/check');

test('our door keeps the EnigmaLS contract', async () => {
  const report = await checkDoor({ url: server.url, tenant: 'acme', secret: process.env.TEST_TENANT_SECRET });
  expect(report.results.filter((r) => !r.ok)).toEqual([]);
});

test('our authorize refuses as the fixtures do', async () => {
  for (const fixture of cases('calls', { kind: 'callback', name: 'authorize' })) {
    await seedPeopleOf(fixture);                       // yours: the fixture's people in your test data
    expect(sameAnswer('calls', fixture, await authorize(fixture.request))).toBe(true);
  }
});
```

| Export | What |
| :--- | :--- |
| `checkDoor(options)` | the whole check; `options`: `url`, `tenant`, `secret`, and `areas`, `version`, `skip`, `exact`, `own` (your cases: `ownCases(folder)`), `timeoutMs`, `fetch`. Answers `{ results: [{ area, name, file, title, ok, problems }], passed, failed, ... }` |
| `format(report)` | the report as the command prints it |
| `ownCases(folder)` | your cases, read from a folder |
| `cases(area, { kind, name, version })` | the fixtures of an area (version 2's: 2.0's and those each later minor version added): `kind` `callback`, `api` or `event`; up to a version |
| `sameAnswer(area, fixture, answer)` | whether your answer is the fixture's, as `--exact` compares it |
| `doorCases({ areas, version, skip })` | the callback cases the check asks |
| `NEWEST`, `MAJOR` | the newest version it knows (<!-- version: newest -->2.11<!-- /version -->) and the major version it checks (`2`) |

For events, test your handlers with `cases(area, { kind: 'event' })`: each fixture's `event` is an
envelope your handler must take, twice without harm.

## The service, stood in for your tests

The other side: your server asking the service. `@essiarab/enigmals-host/testing` (from 0.18.0)
stands in for the service in your server's tests, so they need no copy of it running:

| Export | What |
| :--- | :--- |
| `startFakeService({ tenant, secret, tell, now })` | the calls', messaging's and the key directory's host APIs on 127.0.0.1 (`url`), at their `v2` paths, asked with your tenant's admin token. Every request and answer is held to the contracts, the wire is each door's (a `GET`'s fields in the query, the calls' person in the path, each area's refusals). It keeps conversations as the service does: `conversations` (rosters, read positions), `entries`, `post(key, { from, at, size })` (a member's message, untold), `read(key, user)`, system lines once by their `clientId` (told to `tell` as `message.posted`), `pairs/revoke`, the removals, `report({ key, by, messages, files })` and `reports`, the key directory's `directory`; a two-person call's kept lines as the service keeps them (2.4): `keepLines(callId, { people, startedAt, answeredAt, context, lines })`, read by `calls/transcript`, removed by `calls/transcript/remove` and `users/delete`, exported by `users/export`; `endCall(callId, { reason, relayed })` tells `call.ended` with `lines`; `lines`, the calls by id. The calls' and the key directory's other calls answer as a service with nothing of that person. `asked` lists every call `{ area, name, request }`; `answer(area, name, fn)` answers a call otherwise (an answer, or the refusal as the fixtures write it: the calls' `{ error }` or `{ status, msg }`, the others' `{ code }`); `reset()`; `close()` |
| `fakeStream({ tenant, secret, now })` | the events' streams in memory: `client`, the readers' client port (node-redis's names; `duplicate()` for another connection, `destroy()` cuts its blocked read); `tell(type, data)`, an event checked, signed and written by the service's own writers to `cs:ev:<tenant>` or `cs:msg:<tenant>`; `entries`, what the streams hold |

The repository's own test asks every API case of the fixtures of it, so it cannot drift from the
contract.

## In this repository

The check is `service/comms/src/hostCheck.js` (the command `service/comms/bin/host-check.js`), over
the cases of version 2 (`service/calls/src/host/cases.js` and `service/messaging/src/host/cases.js`,
the fixtures of `contracts/fixtures/v2/`), which the service's own tests read too. `tests/unit/host-check.test.js` runs it against the
[sample app](../../samples/host/server.js)'s server, which passes every check.
The stand-ins are `service/comms/src/testing/`, never loaded by the service; `tests/unit/host-testing.test.js`
asks them every API case of the fixtures through the host kit's own clients, and reads the fake
stream with the kit's readers.
