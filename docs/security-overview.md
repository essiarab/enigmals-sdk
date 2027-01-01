# Security overview

How EnigmaLS protects what people say and send: which keys exist and where they live, what is
sealed and how, what the service can still see, and the limits. It is written from the code and
speaks of the newest release. The exact fields are in the [reference](reference/README.md).

Words used here. **The service**: EnigmaLS, the server side. **The host**: your app and its server.
**Device**: one installation that holds keys (a browser profile, a phone app). **Sealed**: encrypted
on a device under a key the service never has.

## In short

- **Messages and files** are end-to-end encrypted with MLS ([RFC 9420](https://www.rfc-editor.org/rfc/rfc9420)).
  The service stores sealed entries and public keys. It holds no private key.
- **Two-person calls, pair rooms and small meetings** (up to four people) are peer to peer: the
  media is encrypted between the devices with DTLS-SRTP, directly or through a relay that cannot
  open it.
- **HD meetings** go through a media server (an SFU). A room that is encrypted seals every audio and
  video frame with SFrame ([RFC 9605](https://www.rfc-editor.org/rfc/rfc9605)) under keys from an MLS
  group of the room, so the media server forwards frames it cannot open.
- **Keys are made and kept on people's devices.** Your server never sees one either.
- **Metadata stays visible** to the service: who talks to whom, when, and how much. The list is
  below, in full.

## The keys

| Key | Kind | Where its private half lives | What it does |
| :--- | :--- | :--- | :--- |
| Account key | ECDSA P-256 | on the person's devices, wrapped under each device's storage key; in the person's backup, wrapped under the backup key | signs the person's list of devices; its hash is the person's security code |
| Device key | ECDSA P-256, signing only | on that device only, not extractable | proves the device to the service and binds the device's MLS key |
| Storage key | AES-256-GCM | on that device only, not extractable | wraps everything the device stores: the account key, the MLS state, the content keys, the readable messages |
| MLS keys | the suite's (X25519, Ed25519) | in the encryption engine's state, under the storage key | the MLS groups |
| Content key | 32 random bytes, new for every message and every file | on the members' devices; sealed in each member's backup | seals one message or one file |
| Backup key | 32 random bytes | nowhere in clear: wrapped by the person's passkey or recovery code | opens the person's backup |
| Guest key | ECDSA P-256 | in the guest's page, in memory only | a guest's place in an encrypted room, for one meeting |

The MLS cipher suite is the mandatory one, `MLS_128_DHKEMX25519_AES128GCM_SHA256_Ed25519`. The
library is OpenMLS, inside a Rust core that is compiled to WebAssembly for browsers (it runs in a
worker) and bound to Kotlin and Swift for the phone kits. The service runs the same WebAssembly
module of the core's signing and sealing formats (not its MLS part), in Node, where it checks a
signed device list or a device's signature and where it opens the messages a member reported: one
implementation of the formats everywhere.

**The key directory** is the service's list of public keys: each person's account key and their
signed list of devices, with a log in which every revision carries the hash of the one before. A
device is added only with the account key's signature, so the service cannot add one to an account key
it did not make. At a first contact it could hand out another account key altogether: comparing the
security codes shows that. Removing a device needs no signature: removing can leak nothing.

## Devices and backup

- **The first device** makes the account key and its own keys when the person first signs in, and
  publishes the public halves. Nothing is asked of the person.
- **Another device, with one at hand**: the new device shows a QR code (or a 9-digit code, confirmed
  by 6 digits on both screens). The two devices agree on a key (ECDH P-256) and the old one sends the
  account key and the content keys of the history through the service, sealed. The service sees
  ciphertext.
- **Another device, with a backup**: the person opens their backup with a passkey (WebAuthn's PRF
  extension) or a recovery code of 24 words shown once. The backup holds the account key and the
  content keys, each part sealed with AES-256-GCM and bound to its name and revision. The service
  stores it and cannot open it.
- **No device and no backup**: the person's keys are reset by your app (after it checked their
  sign-in again). Messages and files they could read before are lost for them; each chat
  says, as their new device comes into it, that they set up a new device after a reset and that the
  security code changed. (Pages before 0.30.0 say only that the code changed.) Nobody holds a spare
  key: there is no escrow.

## Messages and files

A message is two parts:

1. **The sealed body**: the content, padded to a step (128, 256, 512 ... 4096 bytes, then every
   4096) and encrypted with AES-256-GCM under a fresh content key. Its associated data names the
   conversation, the sender, the sender's device and the message's id.
2. **The key frame**: an MLS application message that carries the content key and the body's hash to
   the members' devices.

The service keeps both and can open neither. MLS gives the key's transport forward secrecy,
recovery after a compromise, and the sender's signature. The sealed body is what lets a person's
later device, or a restored backup, read the history. The cost is said plainly: the long-term
secrecy of old messages rests on the devices and on the backup key, as with any messenger that
keeps history.

- **Who is in a conversation** is your app's answer (the `converse` callback). A removal stops the
  service from accepting further messages until a member's device has committed the removal to the
  MLS group.
- **A limit of that**: the service cannot read such a commit. A member's page that somebody modified
  can drop another member's device from the MLS group, a parent's who comes with a child among them,
  and tell the service otherwise. The other members' devices notice it and add the device back; what
  was written in between may stay closed to it.
- **Edits, reactions, votes, pins and deletions** are entries too, sealed the same way.
- **Deletion** erases the sealed body and the key frame in the service; a tombstone keeps its place.
- **Messages that disappear** (0.34.0, where your roster lets somebody set it): erased in the service
  within about half an hour after their time, and by each device itself, with their keys. An edit, a
  reaction, a vote or a pin goes with its message; in the service up to an hour later, so that its
  time does not tell which message it is about. Whoever read one may have kept a copy, or forwarded
  it to a chat without a timer, where it stays: it tidies up, it protects from nobody in the chat.
- **Files** are sealed on the device under a content key of their own before upload; the service
  stores ciphertext.
- **Search** runs on the device, over what the device has opened.
- **On the device** (the web kit from 0.30.0): files on their way, the list of chats, the names in it
  and the messages already opened on the device are kept encrypted there. The kit's sign-out
  (`client.devices.signOut()`) erases them within seconds. A device you remove from another one erases them the next time it connects; until then, an
  app opened on it shows them for at most 30 days after its last connection.
- **Notifications** are worded by your server (the `notify` callback) and never carry a message's
  text. When your server does not answer in time, the service sends its default: your tenant's name
  and "New message".
- **Reports**: a person who reports messages sends those messages' content keys from their own
  device to the service. The service opens exactly those messages and keeps them as a record, which
  your server collects (`reports/evidence`); a record that is not collected is gone after an hour.
  It is the one way a message's words reach the service and your server, and it opens only what the
  reporter chose. A reported file's type is checked as the kits check a chat's files (the type list
  and the first bytes): `reports/file` answers the type to serve its bytes as, `application/octet-stream`
  for a page or a drawing declared a picture.

## Calls and meetings

| | Path | Media | What a server in the path sees |
| :--- | :--- | :--- | :--- |
| Two-person call | peer to peer, or through a TURN relay | DTLS-SRTP between the two devices | signalling (who calls whom, session descriptions); a relay forwards encrypted packets |
| Pair room | peer to peer, or through a TURN relay | DTLS-SRTP between the two browsers | signalling (who entered, the room's context, session descriptions, network candidates); a relay forwards encrypted packets |
| Small meeting, up to four people | each pair joined directly (a mesh), no media server | DTLS-SRTP between each pair | the same as a two-person call |
| HD meeting, encrypted room | through an SFU | each frame sealed with SFrame (AES-128-GCM) before it leaves the device | sealed frames; who sends, how much and when |
| HD meeting, room not encrypted | through an SFU | encrypted in transit to the SFU | the SFU can open the media |

**An encrypted room** has one MLS group. Every page in the room is a member; a new epoch starts at
every join and every leave, so someone who left cannot open what follows. The SFrame keys come from
the group's exporter, as RFC 9605 says. The room's chat, its Q&A and its caption lines are sealed
with keys of the same group. A guest without an account joins with a one-time key and is shown as a
guest. Everyone in the same group sees the same **meeting code** (from MLS's epoch authenticator),
to compare aloud. A participant the room's record does not know is shown as unknown: the service
can seat nobody unseen.

Your pages choose to encrypt a room (the web kit's `live.encrypt`), and tell a person before they
join when their browser cannot. Encrypted rooms are tested in Chromium and Firefox; video is VP8 or
VP9.

**Recording** is made on the recorder's own device and is never uploaded to the service.

**Captions** are off at the start of every call. The web kit recognises speech only on the person's
own device, with an open model the kit ships (Whisper, with a voice detector), run in a worker of
the page from model files fetched once from the models' address and checked against the kit's
manifest; it uses no browser's or phone's own speech recognition and no server. Where a device cannot, its
captions are off and nothing is sent elsewhere. A reader's device recognises the voices it plays;
where it cannot, the speaker's device recognises its own speech and sends its lines on the call's
own data channel (`<tenant>-data`, between the devices: DTLS, like the call's voice), so the
service carries no line of the web kit's. A person may refuse captions of their own speech. In an
encrypted room the lines are sealed and only sealed; a room in clear has no captions from the web
kit. The phone kits do the same where your app takes their part for it (`enigmals-ai` on Android,
`EnigmaLSAI` on the iPhone). **An app without that part**, and any phone build from before release
0.21, works the older way in its own calls: where `authorize` says `policy.serverCaptions`, it sends
its microphone's audio in short pieces to the service's speech-to-text, which keeps none of it, and
its lines pass through the service's relay in readable form (they reach your server only where the
policy says `keepCaptions`). Say `serverCaptions: false` and no audio is taken. The service is told only that someone reads captions or keeps a transcript
and who allowed or refused (`captions-shown`, `call-ai`, `call-ai-consent`, recorded on the call
without content), and counts uses from fixed lists of labels (`ai-usage`).

A transcript is kept only on the device of the person who keeps it (and their other devices,
through their own encrypted vault), at most 30 days unless they keep it; every other person of the
call is asked in every call and no answer is no: their words are written only while their yes
stands.

**A two-person call's kept lines** (calls host interface 2.4, `policy.keepLines`) are the one place
the service stores what was said in a call, and only where your tenant asks for it in that call's
policy. From the answer to the end, each caption line once, as its speaker's own signed-in device
sent it, the first 2,000 lines of at most 500 characters. Each line (who said it, when, what) is
sealed before it is written, in the store while it waits and in the database (`callLines`):
AES-256-GCM under your tenant's lines key, derived from the service's seal key (`CALLS_SEAL_KEY`,
or your tenant's own) with your tenant's id, bound to the call and the line's place. A dump of the
database or the store holds no word of a call; only your server reads them back
(`calls/transcript`). They are deleted your tenant's `calls.lines.keepHours` after the call ends
(24 hours unless you choose 1 to 72), by a TTL index, and earlier when your server removes them
(`calls/transcript/remove`) or a person's account is deleted; a caller starts at most
`calls.lines.perHour` such calls an hour. Your pages show both people your notice that the call's
lines are kept, as before.

**A small meeting's chat**, in a meeting that has no group conversation of its own, is relayed by the
service in readable form to the people in the call and kept nowhere. A group's call shows the group's
conversation, which is sealed as any other.

## What the service sees

The service must route and count, so this stays visible to it:

- **Who talks to whom**: a conversation's members and your key for it; who called whom.
- **When and how much**: the time, the sender, the sending device and the padded size of every
  entry; that an entry was deleted; the number and size of files.
- **A chat's timer** (0.34.0): after how long its messages go, who set it and when; when each message
  goes, and for an edit, a reaction or a pin the hour its message goes.
- **Reading**: each member's read position and each device's delivery position.
- **Each device's own state** (0.28.0): the web kit's version it runs, when it last said so, how many
  messages of others opened there or did not (numbers of all its conversations together, added to
  your tenant's counters with no person and no device), and the last failure that made a conversation
  stand still there: a name, a code and a script line, never a word. The version, the time and the failure are
  kept for a month.
- **Devices**: how many a person has, their kind, when each was added or removed; public keys.
- **Calls**: when, how long, voice or video, relayed or direct, the network candidates in the
  signalling, a guest's typed name, a room's people, roles, raised hands and reactions. Where your
  policy says `keepLines`, a two-person call's caption lines, sealed at rest and deleted after your
  tenant's hours (above).
- **Network**: addresses in transit (the access log keeps them masked), push tokens.
- **What your server told it**: opaque ids, display names, a picture's address, a language, and the
  id your call token gives a session (`sid`, a name of your choosing). Never an e-mail address, a
  password or your session's credential.
- **A person's pages**, for every tenant, whether or not your server answers the `presence`
  callback: how many pages they have connected, whether each says it is on screen (the web kit
  says `visibility` on every page, from 0.12.0) and whether it is idle (when your page says so, or
  the kit by its own rule where your client sets `presence.idleAfterMs`, from 0.18.0). Your
  server can ask it: who has a page connected or on screen (`presence/shown`, `presence/online`,
  `notices`' `shown`), and the service says it in messaging's `notify` request (`shown`) and a
  ring's `onScreen`, also for a person who hides.
- **Presence**, for a tenant whose server answers the `presence` callback (only these depend on
  it): the person's status (`online`, `away`, `busy`, `in_call`, `offline`, worked out from their
  pages, their call lock and their standing), the standing your server sets (`available`, `busy`
  until an instant or with no end, `hidden`), and per viewer which of the ids their page asked
  about your server lets them see (never why). A person a viewer may not see reads `offline` to
  them, as one who hides does. Where your tenant's record has the service keep the person's choice
  (`presence.choice: service`, calls host interface 2.4), that choice: a mode and an instant.
- **Where people are**, only for a tenant whose server says `locate` of people (messaging host interface 2.9):
  that a person shares their place in a conversation, how (`once`, `live`, `standing`) and until when, and when a
  new place came. **Never the place**: it is sealed on their device for the conversation's people, always of one
  size, and signed by it, so that nobody else can make one up. The latest alone is kept, until the share ends, in a
  store that lives in memory and writes nothing to a disk (`redis-places`). Your server can read who shares and end a share (`locations`, `locations/stop`).
- **A phone that gives its person's place with the app closed**, only for a tenant whose server says `away` of people
  (messaging host interface 2.10): the public halves of a key made in the phone's hardware for places alone, the
  device's certificate of it (30 days at most), the push address, the app's version, when it answered last and why it
  could not. Never the place, and **not who asked for it**: neither you nor the person can learn that from the service.
  The phone posts by that key, with no session; the row goes with the device, the session, the account, the
  certificate's end and your server's word.
- **The unread reminder**, only for a tenant whose record sets its delay (`messaging.unreadAfterS`,
  off until then): which member has not read which conversation since when, from read positions and
  the times of messages only, until they read it or it is told to your server
  (`conversation.unread`). Never a message's words.
- **Group conversations the service keeps**, only for a tenant whose record turns them on
  (`messaging.groups`, messaging host interface 2.4): **a group's name and its member list are
  stored in clear, as metadata**, as a room's title and
  its sign-ups are: a person who is asked must see the group's name and its people before they
  join, before they hold any of its keys. With them: who made the group, who asked whom, each
  person's state (`invited`, `joined`, `declined`, `left`, `removed`) and when. The name (at most 60 characters) is
  the only free text. From 2.11, where your server says that people come with a member (a child's
  parents), who comes with whom, since when and until when. **The group's messages stay end to end encrypted**: the service orders and
  delivers them and never reads them.
  Somebody added later reads from when they came. Where your server says that they read from the
  beginning, each member's device asks your own server first, and says so in the chat before it gives
  anything; our service's word alone does not open the past to them. Three limits: the first time a
  device sees a person, and again after a reset, which the chat says, it takes their keys as our key
  directory gives them, until the two compare the security code; in a group of more than 20 people, a
  device that was away goes by our service's word for what it had missed; and pages before 0.30.0 go by
  our service's word on when somebody came, ask nobody and show no line.
  Your server reads a group back (`groups/get`, `groups/of`, 2.5) with its admin token, as it reads
  its conversations: the same metadata, never a message.
- **Your server's notifications** (`push/send`, 2.3): the title, text, address, tag and badge your
  server wrote for each person, in the service's memory while it encrypts each for one browser (Web
  Push) or hands it to Google's FCM (and Apple's push service for an iPhone) for a phone, then gone:
  never written to its database or its logs, but for one that waits for a person's quiet hours to
  end (below). Counted (`pushSends`). A ring's notification (`policy.ringPush`): the caller's display
  name and your locator for the person rung, kept in the service's store until the ring ends (a
  minute at most; a ring to a small meeting, `policy.meetingPush` of 2.4, two minutes).
- **Your server's notices**: each one's code, the people it went to, and its `data` (an object of at
  most 2 KiB that the service passes on and does not read). Your server should keep it to ids, kinds
  and counts and let your pages read the rest from your server: nothing but the 2 KiB cap enforces
  that.
- **Chat extras**, only for a tenant whose operator switched them on (each is off until then,
  `registry messaging <tenant> previews|gifs`; the tenant's server cannot switch them):
  - **A link preview**: the web address a person's own page asks a preview of. The page chooses it
    (the web kit's `firstLink` takes a message's first address, on the device, from the words it
    already opened); the service sees that address and the person who asked, never the message it
    is in nor the conversation. It reads the page from the public internet only (never a private,
    loopback, link-local or other reserved address, checked again at every redirect, at most three),
    only where the site's robots.txt allows it for the service's agent name (a site that refuses
    gets no request for the page; its robots.txt rules are kept a day),
    with its own user agent and nothing of the person (no cookie, no referrer), at most 256 KiB
    within 5 seconds, and answers its title, description and site name as text, never an image or a
    script. The page's site sees the service's address, never the person's. The answer is kept a day
    in the service's store, per tenant, under the address's SHA-256 (a page that says nothing too),
    so that a conversation's readers ask the site once.
  - **A GIF search**: the words searched and the person who searched. The service asks the
    tenant's provider (GIPHY) with the tenant's key, from the service's own address: the provider
    never learns who searched. The answers are kept an hour per tenant, rating, language and the
    words' SHA-256. The pictures (the picker's and a GIF a message carries) are then loaded by the
    person's browser from the provider's media hosts, so the provider sees that browser's network
    address and which GIFs it shows, as with any picture on the web: the service does not proxy
    them. The address a GIF message carries is inside the message, end to end encrypted, and every
    receiving device refuses one that is not on the provider's media hosts.
  - Counters: a person's searches and previews against their budget (30 a minute and 300 an hour
    each), keyed by their id and gone with their window.

What presence and notices keep:

- each person's last status told, written only when it changes (no heartbeat, no list of
  connections), and kept until it changes, until the person goes offline (it is then deleted), or
  at most 24 hours after it was last written;
- counters: a person's presence events (`presence:of`, `presence:idle`) against their budget, one
  counter for the minute and one for the hour, keyed by the person's id and gone with their window;
  your tenant's notices, counted for the minute's limit (`CALLS_NOTICES_PER_MINUTE`), in your usage
  (`notices`, the people each call named, per day and for the month) and in the service's metrics
  (`calls_host_notices_total`, and `calls_presence_changes_total` for the statuses told), and
  whether a tenant's server answered when last asked (`calls_host_down`);
- your server's answers on who may see whom, in the memory of the process while the viewer is
  connected, and nowhere else;
- where your tenant has the service keep the person's choice: one row a person whose choice is not
  Available (`presenceChoices`: their id, `busy` or `hidden`, a Busy's end), a Busy with an end
  removed at its end; in their export (`users/export`'s `presence`) and deleted with their account;
- no notice: it is delivered, not stored.

What the phones' registry keeps, where your tenant's record says `phones: 'service'` (calls host
interface 2.5): one row a phone in `phones`, for as long as it is paired and at most 180 days after
it was last seen (a TTL index): the person's id, the app's push token (FCM's, as messaging's
notifications already keep a phone's token, the address the push service is asked to deliver to)
and platform and app, an iPhone's PushKit token, the public half of the app's call key, the call
protocol it speaks, what its app said is missing for its calls (permission names), the same phone's
browser subscription address, the session whose page paired it, the language its page said, when it
was paired and last seen (written at most once a day), and the SHA-256 of its avatars' lookup token
(never the token). Tokens are never in an answer, an export or a log line. A pairing code is kept
only as its hash, five minutes, once. Device metadata only: the service was handed all of it at
every ring before. The row goes when its person signs out there, when the session that paired it
ends, when the account is shut out or deleted, when the push service no longer knows the token, and
when the token moves to another account (the old account's row goes). A notification extension's
lookup asks your server's `people` callback each time; nothing of its answer is kept.

What quiet hours keep, where your tenant's record turns them on (calls host interface 2.5): a
person's window in `quietHours` (on or off, its start and end, a time zone), until they or your
server change it or their account is deleted. A notification that may wait (your server's
`push/send` that says `hold`, never an urgent one; a message's notification unless your `notify`
answer says `hold: false`) to a person inside their window is **held sealed until their quiet hours
end, then deleted**: its title, your locator, its tag and the line a phone would show, never its
text, sealed before it is written in `heldPushes` (AES-256-GCM under your tenant's quiet key,
derived from the service's seal key, `CALLS_SEAL_KEY` or your tenant's own, with your tenant's id,
bound to the person), with the account it is about and when its summary goes. When the window ends
the service opens them once to send one summary (your tenant's name over up to five titles), then
deletes them; a held one is gone a day after its window by a TTL index whatever happens, at most 200
are kept a person, and a block (`pairs/revoke`) or a shut account (`users/shut`) takes out what is
about that person at once. A person's export holds their window and what waits for them, opened; the
deletion of their account removes both, and what is held for others about them. Without the seal
key nothing is held: the notification is sent. Without the switch, nothing is held and no sweep runs.

What the groups the service keeps hold, where your tenant turned them on: one document a group in
`msggroups` (its id, its name, its creator, a row a person ever asked with their state, who asked
them and the times, who came with whom where your server said so, its roster's revision), kept until your server removes the group
(`groups/remove`) or the last person in it is deleted; and, a day each, two counters a person a day
(groups made, people asked) for the budgets. Never a message.

A block your server asks with `rooms: true` (`pairs/revoke`, calls' host interface 2.5) also takes
each person's rows out of the rooms the other hosts that are not over, so an invitation or a
sign-up made before the block no longer opens such a room or its meeting link's details: your
`room` callback is asked again at their next read or join.

What the unread reminder keeps, where your tenant set its delay: one sorted set of your tenant in
the store that never evicts, a member `<person id>|<conversation id>` scored by when the first
message they had not read came, added at a message only where none is there, removed when they
read it or when it is told to your server (at most the delay later). Nothing else; nothing for a
tenant without the setting.

And what it never has: a private key, a message's words or a file's content (but those a member
reported), a recording, or the media of a peer-to-peer call, of a pair room or of an encrypted room.
A call's words only as its caption lines, where your policy keeps them (`keepLines`), sealed.

A deployment's public entrance sees what the service sees as it passes: where a provider's network
stands in front of the service and ends TLS there (Cloudflare, for the hosted service), everything
between a device and the service crosses it, sealed content as sealed as the service holds it.

## What your server can export and delete

For a person's data export (an access request), your server asks each host API's `users/export`;
for an account's deletion, messaging's and the key directory's `users/delete` and the calls'
`DELETE users/<id>`. An export holds:

- **Calls**: the person's call records, call events, call links and their part of the rooms, and,
  where the service keeps it (2.4), their presence choice (`presence`; deleted with the account,
  `deleted.presence`) and the kept lines they said in each two-person call whose lines are kept
  (`lines`; an account's deletion deletes both people's lines of every such call it was in,
  `deleted.lines`), and, where the service keeps your phones (2.5), their phones (`phones`: the
  platform, app, call protocol, checklist and when each was paired and last seen, never a token, a
  key or a session; deleted with the account, `deleted.phones`).
- **Messaging**: their conversations (your key, kind and context) and their own entries as stored,
  still sealed (the readable copy is made on their device), and, from messaging's host interface
  2.2, the devices they registered for message notifications: browser or app, an app's platform, a
  browser's push service, a fingerprint (the first 16 hex digits of the SHA-256 of the endpoint or
  token, the same at every export), the language, when it was first and last registered; and, from
  2.4 where the service keeps your tenant's groups, every group they have a row in (its id, key and
  name, whether they made it, their state, who asked them and when, and the others' ids and states; from 2.11 with whom they came, and the others with theirs).
  A deletion takes them out of each group (`deleted.groups`).
- **The key directory**: the public part (account key, device list, its log).

A device's push credentials are never exported: a browser's endpoint (its address is what anyone
holding it can push to) and its keys, a phone's token, nor the session that registered it. A
deletion forgets the devices (messaging's `users/delete` counts them in `deleted.devices`; the
calls' `DELETE users/<id>` forgets them too); a store that fails refuses the call, so your server
asks again instead of leaving them behind.

## Tenants

One deployment serves many tenants. Every record carries its tenant and every query is scoped to
it. A tenant has a shared secret of its own; your server signs a call token of at most an hour for
each session, and the service takes it only from the origins your tenant lists. The service asks
your server's callbacks with a host token of 60 seconds. A tenant's secrets in the registry are
sealed with AES-256-GCM, and the console signs in with passkeys only.

## Limits

End-to-end encryption protects stored data, backups, the relays and a passive network. It has
limits, and they are these:

1. **The code a page runs comes from your site.** A server that turned hostile could serve a page
   that sends plain text elsewhere. A strict Content-Security-Policy, no third-party script and
   Subresource Integrity on the kit's files are the guards a site can add.
2. **A person's own device**: malware, an unlocked phone, a screenshot, a participant who records
   with another tool.
3. **A person's own choices**: reporting a message, turning captions on, sharing a file.
4. **First contact.** The first time two people talk, each takes the other's account key from the
   key directory. Comparing security codes (60 digits, or a QR code) closes that. From 0.35.0 the
   service keeps a key log for your tenant (unless its operator switched it off): a private
   record of everybody's keys that only grows. The web kit's devices check it by themselves and warn
   where a key does not fit. It finds a false key, it does not prevent one: the first message can be
   on its way before. The keys a phone's app relied
   on for a call are compared when your page is opened next, not during the call. The log had no outside review.
5. **A call's signalling** (a two-person call's, a small meeting's, a pair room's). The devices' DTLS
   fingerprints travel in the signalling. From 0.32.0 the web kit signs them with the device's key and
   checks the other side's, where your app gives the call engine `identity`. A connection that was
   changed on its way and still carries a signature is refused, and a call whose `security` is
   `verified` has nobody in between, as far as limit 4 allows. The check can take a few seconds. The
   call starts meanwhile as `unchecked`, and ends if the check fails (from 0.33.0). The phone kits
   sign and check their two-person calls from 0.34.0, once the page inside your app put the phone's key on
   the person's device list. A call without a signature goes on as `unchecked`: a hostile signalling server that takes the
   signature off could still sit between two callers. From 0.34.0 a pair room is signed and checked
   where your page says whom the person meets (`person`), and a call link's guest can check that they reached the link's
   maker, where your page puts the link's `ownerKey` in its address after the `#`. Without these, both stay
   `unchecked`. A guest's call that the maker takes in their phone's app can be checked from 0.35.0, where a page of
   the maker's was open in the last 30 days; else it is `unchecked`. Somebody who has a lost phone open, and the
   service's help, could pass for its owner to a guest until those days are over.
6. **Other members** can copy what they can read. Breakout rooms are separated by what the media
   server forwards and by a different SFrame context, not by separate groups.
7. **Availability.** The service can drop, delay or refuse; it cannot read or forge.
8. **Safari** in encrypted rooms is not checked yet.
9. **No outside audit** of EnigmaLS's own code has been made, and none is planned. OpenMLS has a
   published third-party audit.

## Where to read more

- [The messaging protocol](reference/messaging-protocol.md) and [the call protocol](reference/call-protocol.md): every event on the wire.
- [The key directory's host interface](reference/keys-host.md): a person's key reset, export and deletion.
- [Versions and deprecation](reference/versions.md).
