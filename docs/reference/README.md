# Reference

Every contract between your app and EnigmaLS, with the version each is at: version 2 of the
protocols, <!-- version: calls -->2.9<!-- /version --> of the calls' host interface and
<!-- version: messaging -->2.11<!-- /version --> of messaging's. 2.0, served since release 0.10.0, and
every minor version since are still served, as each minor version only adds. Version 1 ended with release 0.10.0: [versions.md](versions.md). Start with the [developer's guide](../guide.md) if you have not built
anything yet; come here for the exact fields.

<!-- generated: versions -->
| Contract | Version served | Code |
| :--- | :--- | :--- |
| [Calls host interface](call-host.md) | 2.9 (`v: 2`) | `@essiarab/enigmals-host/calls/contract` |
| [Messaging host interface](messaging-host.md) | 2.11 (`v: 2`) | `@essiarab/enigmals-host/messaging/contract` |
| [Key directory host interface](keys-host.md) | keys-2 (`v: 2`) | `@essiarab/enigmals-host/keys/contract` |
| [Call protocol](call-protocol.md) | 2 | the web kit and the phone kits |
| [Messaging protocol](messaging-protocol.md) | 2 | the web kit |
| [Key directory protocol](messaging-protocol.md#the-key-directory) | 2 | the web kit |
<!-- end generated -->

## The documents

| Document | What it covers | Who needs it |
| :--- | :--- | :--- |
| [call-host.md](call-host.md) | The calls' host interface: tokens, the callbacks your server answers (`authorize`, `people`, `device`, `translate`, `members`, `room`, `presence`), the host API your server calls, the events your server reads | Every app's server |
| [messaging-host.md](messaging-host.md) | Messaging's host interface: the callbacks `converse`, `notify` and `group`, its host API, its events | An app with messaging |
| [keys-host.md](keys-host.md) | The key directory's host API: a person's key reset, export, deletion and suspended devices | An app with messaging |
| [call-protocol.md](call-protocol.md) | What a page or a phone and the service say over the socket during a call | Only if you write your own client; the kits speak it for you |
| [messaging-protocol.md](messaging-protocol.md) | What a device and the service say over the socket for messages and keys | Only if you write your own client |
| [host-check.md](host-check.md) | The host check: the contract's test harness, run against your own server | Every app's server, in its tests and before it goes live |
| [versions.md](versions.md) | What has a version, what may change inside one, and the deprecation rule | Everyone who upgrades |

## How these documents are made

The words around each table are written by hand. The tables between the marks
`<!-- generated: … -->` and `<!-- end generated -->` are made from the contract files themselves:

- the schemas of each host interface (`@essiarab/enigmals-host/calls/contract`,
  `messaging/contract`, `keys/contract`; in this repository `service/*/src/host/contract.js`) and
  of the protocols (`service/*/src/socket/schemas.js`), with the values they share
  (`shared/values.js`: an id, a context, a locator);
- the fixtures (`contracts/fixtures/v2/`, shipped in the host kit as
  `@essiarab/enigmals-host/fixtures/<folder>/<file>.json`): one JSON file per case, with a title,
  the request and the answer (or the event). The service's tests, the kits' tests and
  [the host check](host-check.md) all read the same files.

Version 1's contracts and fixtures left with release 0.10.0: these files are version 2's alone.

`node contracts/make-reference.js` writes the tables again; the repository's tests fail when a
contract changes and its document was not made again (`tests/unit/reference-docs.test.js`). So a
table here is never older than the code it describes.

In the tables, "Since" is the version with a fixture of that name (2.0, or the later minor version that added it), "Required" says whether the
field must be there, and "When" names the variant of a field that has several (an allowed callee
and a refused one, for example).

## Words you will meet

- **Tenant**: your app, as the service knows it. It has an id (2 to 20 lower-case letters and
  digits, a letter first, such as `acme`), a shared secret and a few settings. One deployment of
  the service serves many tenants; nothing crosses from one to another.
- **Host**: your app's server, the side of the contract that is yours. The service asks it
  questions (callbacks) and tells it what happened (events); it asks the service to act (host API).
- **Door**: the address where your server answers the service's callbacks, on your internal network.
- **Fixture**: one written case of a contract (a request and its answer, or an event). The people in
  them (Ana, Ben, Cara, Dan, Eve, Finn, Gus and Cleo Fixture, guests Gia and Gus) are made up, and
  their ids have every shape an id may take on purpose.
- **Id**: a person's, a group's or a phone's id is your app's own, opaque to the service: 1 to 64
  characters of `A-Z a-z 0-9 _ -`, never starting with `guest_` (the service's prefix for a call
  link's guest). The service and the kits compare ids and order them by their bytes, and read
  nothing in them; case matters. Not an e-mail address or a phone number: an id stands in every log
  line and key.
- **Context**: what a call or a conversation is about, as your app has it: a flat object of at most 8
  names, each a string of at most 200 characters or null, at most 512 bytes (`{ "order": "A-1042" }`).
  The service keeps it and gives it back unchanged; your `authorize` or `converse` answer is what it
  keeps.
- **Locator**: where something opens in your app (a path of your site, a deep link, a screen's name),
  1 to 500 characters. The kits hand it to your app unchanged and never make one.
