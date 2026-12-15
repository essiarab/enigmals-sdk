# Changelog

## 0.23.0 - 2026-12-15

Groups of up to 256 people (docs/design/large-groups.md), built in one release. **First:**

- **No way back below 0.23.0 for a device.** A page or release older than 0.23.0 cannot open a
  device's store that this release has moved (below): its encrypted conversations are unavailable
  until the page is at 0.23.0 again. Nothing is lost. Roll back to 0.23.0 or later only.
- **A host takes both kits of this release together** (`@essiarab/enigmals-web` and
  `@essiarab/enigmals-host` 0.23.0), and the service's operator runs the members' move with the
  deploy (`members move apply`, deploy/README.md, in its order): the service of 0.23.0 does not
  start on a store of 0.22 (its log names the move), nor does 0.22.5 read the moved one
  (`members revert` writes it back for a rollback, before 0.22.5 starts).
- **Every tenant stays at 50 members.** The code holds 256; a tenant's ceiling
  (`messaging.ceiling`, 50 unless its operator says more: `registry messaging <id> ceiling <n>`)
  bounds the groups the service keeps and the rosters its host states. A ceiling above 50 waits
  for the phones' measurements (large-groups.md 16.6).
- **A service copy is given 320 MB and a heap of 176 MB** (256 MB and 96 MB before): on the lab
  stack a copy holding 768 sockets with a heap of 96 MB spent its time collecting: 2.5 s of the
  service's CPU a message instead of 17 ms, 56 s for 255 reads instead of 0.9 s. With heaps of 160,
  176 and 192 MB it ran alike (22 to 27 ms a message in a run of 120) and held 196 to 200 MB; 226 MB
  was the most held (the heap of 192, a run of 600). An operator who sets the copies' memory sets
  these.
- **Groups as they were, unless a tenant asks for more:** a tenant's record that names none of
  `invite`, `moderate` and `lapseDays` keeps 0.22.5's groups exactly (the owner and admins ask
  people in, an author alone redacts, an invitation never lapses; the same answers to the host
  fixtures of 2.4 and 2.5, the host asked as before), and stays a record 0.22.5 opens. A tenant
  names them for 0.23.0's (`registry messaging <id> groups on invite=members moderate=on
  lapse-days=30`); `<setting>=default` takes one out again, before a rollback below 0.23.0.

**Messaging protocol 2 and the host interface 2.6** (additive: an older page and host keep
working up to 50 members):

- Added: `conv:watch`, `msg:reads`, `conv:notify`, `mls:info:give` and `mls:info:wanted`,
  `grp:role`, `grp:set`, `grp:quiet`; `msg:send`'s `to` (whom a message is for, for the
  notification, kept nowhere) and `for` (a quiet key share's sealed content for some alone: `''`
  to every other reader, live and in `msg:history`); `mls:publish` and `mls:claim`'s `cred`;
  `mls:info`'s `wait`; `mls:needed`'s `by` (the device the service names to commit); a
  conversation's `count`, `cred` and `mine.notify`; `conv:changed`'s one row (`member`) above 50
  members; a group's `count`, `admins`, `settings`, a row's `role` and `quiet`, `grp:get`'s pages
  of 100 (`after`, `limit`, `next`). The numbers in one place: `contracts/fixtures/v2/kits/large.json`
  (`hintsAbove` 20, `largeAbove` 50, `membersMax` 256, `rowsMax` 512, ...), pinned by the service
  and every kit.
- Host interface 2.6: rosters to 256 members in and 512 rows, `can` may hold `moderate`;
  `message.posted`'s `toCount` (above 50 readers `to` is `[]`: the host's stream entry stays
  under 0.5 KB, 417 bytes at 256); `conversation.read` told at most every 30 s a member above 20;
  `notify` asked only for readers about to be notified, in batches of 20, four at a time; a
  `group`'s `alongsideCount`, `group.changed`'s `count` and the actions `role`, `set`, `quiet`;
  `groups` (PUT), `groups/get`, `groups/of` and the export with rows to 512, `role`, `quiet`,
  `admins`, `invite`, `send`, `count`; `groups/of` within 2,000 rows a page. The registry's
  `messaging.groups` gains `pending`, `admins`, `invite`, `moderate` and `lapseDays`, and
  `messaging.ceiling` is new. Up to 20 members the host is asked `notify` of every reader as before,
  a device registered or not; above 20 only of the readers about to be notified (a device
  registered, not muted, not notified of the conversation in the last five minutes).

**The service** (one image, `enigmals-service` 0.23.0):

- Changed, the store: a conversation's members are rows of their own (`MsgMember`) and its MLS
  group's devices a document (`MsgGroupDevices`); a send writes the conversation's head and the
  entry, a read one row. A welcome's body is kept once a commit (`MsgWelcomeBody`). Measured on
  the lab stack, a group of 256 on 768 sockets: a message 3 to 14 KB of MongoDB's data files and
  14 to 16 ms of the service's CPU (29 KB and 24 ms before), its acknowledgement 20 to 22 ms at
  the median; 255 members reading one message 765 read events (195,840 before) and 0.75 s of CPU
  (2.6 s). The members' move (`service/comms/bin/members.js`, `members verify|move|revert
  [apply]`) moves a 0.22 store, a conversation at a time, resumable.
- Added, groups of up to 256: an owner and up to 20 admins (`grp:role`), the group's settings
  (`grp:set`: who asks people in, who sends, an announcement group), read-only members
  (`grp:quiet`), up to 50 invitations unanswered at once; the tenant's ceiling; a large group
  read a page of 100 at a time.
- Added, at size: above 20 members typing and others' read marks go to the pages that watch the
  conversation (`conv:watch`) and a reader's own devices; who read a message is asked
  (`msg:reads`); a member chooses their notifications (`conv:notify`: all, mentions, off, muted
  until); one notification a reader every five minutes a conversation but for a message that
  names them.
- Added, MLS delivery at size: key packages by credential version (version 2 alone above 50
  members: a device of an older page is left out, and its claim refused), the device that
  commits named by the service (the person's own, else a moderator's, else anyone's connected),
  the group information asked of the group's connected devices above 50 members.
- Added, the calls: a call from a group of more than four rings only the one to three people the
  caller picks (`meeting-start`'s `invite`; without it the code `pick`); the others see the call
  (`group-call`, `group-call:state`) and ask to join (`meeting-ask`, answered with one tap from
  inside: `meeting-admitted`; an ask lapses after 30 s; the new refusal `ask` for a member who
  presses Call while a picked call runs). A group of four or fewer rings everyone as before. Call
  host interface 2.6 (`members` up to 256). The socket packet is 1 MiB.
- Added, the key directory: `id:mls`, a device's MLS signature key bound by its device key, kept
  and answered inside its certificate (`mls?: { key, sig }`).
- Changed: a read writes the member's row alone; the other members' devices of a conversation of up
  to 20 members get the read mark at their next sync, which reads the members' rows' times. A group
  of 4 (100 messages, every other member reading each) writes 337 KB of MongoDB's log against
  0.22.5's 314 KB, 500 documents against 400 (the sender's own row), and half the data files' bytes;
  the 255 reads of a large group write a tenth of 0.22.5's bytes.
- Fixed at the integration: a quiet key share's `for` was dropped by MongoDB's model (every reader
  was given its sealed content); the members' move takes the old fields out of the heads (a head
  of 256 that kept them was rewritten whole, 60 KB, at every send), makes the rows' indexes first,
  takes away a revert's stray rows and writes every group's devices; `members revert` puts welcome
  bodies back and removes version 2 key packages.
- Fixed at the review: a member removed is out at once even after a statement that stopped
  between its rows and its head (a crash); a member who left watches nothing live and asks who
  read up to their end alone; a member back in starts with no first-device mark nor notification
  setting of before; a sync reads the heads and rows changed since its time (a person's rows
  indexed by their change; another member's read marks by `{ conv, changedAt }`, and at a first
  sync those of conversations of up to 20 members alone); a call's asks are closed for a picked
  call alone. At the second review: a copy that finds a store of 0.22 refuses before its server
  listens (no route served first); a statement that takes over the hold of one stopped past its
  time tells every member and raises the head's time; `members revert` reads welcome bodies as
  they come.

**The core and the web kit** (`enigmals-core` 0.6.0):

- Changed, the core: a sender's message keys are a record of their own (`SenderKeys`), so a
  message writes its own epoch's tree and its sender's keys alone (2 KB a message at 768 devices
  where every member wrote); the compact form is read straight into its values, no JSON between;
  a group is loaded when first used (`loadGroup`) and a device starts from its own records (ten
  groups of 768 devices: 0.06 ms; one group loaded in 11.6 ms on a desktop, 63.5 ms on the slow
  stand-in). The WebAssembly: 548,485 bytes gzip (84 % of its budget). L1's and 0.4.0's stored
  forms keep reading (`contracts/fixtures/e2ee/mls-store-l1.json`).
- Added, credentials by reference: a version 2 leaf is `{ v: 2, user, device }` (75 bytes),
  checked once against the device's published binding and remembered (a joined group usable in
  about 0.9 s; the rest of a 768-device group's leaves swept 8 a step).
- Fixed at the review: nothing is sealed for a leaf this device has not checked (the first eight
  at a join, every one before a send; one that does not check is removed first, and the send is
  refused `uncertified` while it is there); a key share for one carries `for` above 20 members
  only, so a page of 0.22.5 is never given a share's sealed content as `''`; a record left in an
  older store's JSON reads as that JSON says. At the second review: a removed member's leaf, until
  the commit that removes it, is not taken for a stranger's (no `uncertified` notice during the
  committer's wait); a send refused `uncertified` asks the leaf's removal once; a send reads its
  group's leaves again only when the epoch, the roster or the checked leaves changed.
- Changed, the conversation driver at size: the committer's wait (a device not named waits 2 s
  and up to 20 s more), at most 50 devices a commit, key updates every 30 days and `msg:got` once
  a minute above 64 devices, catch-up however far behind (`catching-up { conv, left }`), one
  sharer of the keys a late member reads from, 8 KB thumbnails above 50 members, `mls:info:give`.
- Changed, the vault: key pages are written as bytes (50 bytes a key sealed, not 101; 0.22's
  pages still read); a conversation of more than 50 members keeps the keys of its newest 50,000
  entries; at 90 % of the vault the oldest pages of its large conversations go, and a
  conversation of up to 50 members loses nothing (its pages are refused when the vault is full,
  as before); a restore reads every page. A year of five busy groups of 60: 12.6 MB
  in 993 blobs (92.3 MB and 3,565 before).
- Added, the web client (`docs/design/web-client.md`): people by the host's lookup
  (`ClientConfig.people`, `usePeople`, 600 kept), lists drawn a screen at a time
  (`useWindowRows`), `useGroupMembers`, `useMentions` (and `msg:send`'s `to`), `useReads`,
  `useNotifySetting`, `useGroup`'s `role`, `admins`, `settings`, `powers` and actions,
  `useConversation`'s `behind`, `useCallPicker`, `foldCallLines`; the call engine's
  `startGroupCall`, `askToJoin`, `admit`, `groupCallState` and `useGroupCall`. A sample of a class
  of 256 on a phone (`samples/web/large/`).
- Changed, the phones: the notification extension keeps 600 people (200 before).

### Release 0.23.0's first step (L1, `enigmals-core` 0.5.0)

- Changed, the core (`enigmals-core` 0.5.0, docs/design/large-groups.md 4.2, step L1): opening or
  sending a message no longer rewrites a record that grows with every member's keys and credential.
  The group's message secrets keep the message keys alone; the members of each of the two past
  epochs OpenMLS keeps are a record of their own (`PastMembers`), written once when the epoch ends
  and deleted when it is no longer kept. Every record is written in a compact form: a byte is a byte,
  not a number in a JSON list, and a field's name is written once a record. At 768 devices with
  700-byte credentials an opened message writes 15 KB instead of 3.85 MB (98 KB once every member
  has sent in the epoch, instead of 4.18 MB), and opening or sealing one takes 0.1 to 0.6 ms instead
  of 7 to 16 ms (Node, desktop); at 20 devices 2.6 KB instead of 100 KB. A device's whole store is a
  third of what it was (1.97 MB instead of 6.18 MB at 768). Starting a device from its store is
  slower: 55 ms instead of 33 ms for a group of 768 devices.
- Changed, a device's stored records move to the new form when the device starts (the records an
  older core wrote are JSON and read as they are; the engine's next transaction writes them again,
  split and compact). Nothing is lost and no group is joined again.
- **No way back below 0.23.0.** An older page or release cannot open a store this release has
  moved: its core fails to open the device (`conversation-error` with the code `state`, at each
  try), so its encrypted conversations are unavailable. Nothing is lost: they read again as soon as
  the page is at 0.23.0 or later. A rollback below 0.23.0 therefore makes every encrypted
  conversation unavailable, for every person whose device has started on 0.23.0, until the release
  goes forward again. Roll back to 0.23.0 or later only.
- Added, the core and the web kit: a store written by a newer core than the page's is refused with
  its own code, `newer` (the core's `CoreError`, the engine's `conversation-error` with `conv` null,
  the client's `error`), said once and never tried again, so that a page can ask the person to
  reload instead of failing at every try. The first bytes 0xC2 to 0xCF are kept for the record forms
  of later cores. Pages from 0.23.0 on have it; older pages cannot.
- A members record is named by its epoch and the first 8 bytes of its SHA-256 (a record that is not
  the one named does not read, and its group is set aside and joined again, as a broken one); what a
  record reads as is bounded (64 times its size); the move rewrites one record at a time.
- The WebAssembly rebuilt: the MLS module 1,356,483 bytes (49 KB more), 544,397 gzip (84 % of its
  budget); the seal module's bytes changed only by the core's version string inside it; the native
  front (UniFFI) is unchanged.
- `core/bench` measures 6, 20, 60, 256 and 768 devices with a credential of real size, what a sender
  writes, a busy epoch (every member sends once) and each record's size; `node core/bench/run.mjs
  node 60 256` names the sizes.

**The phone kits' tests**:

- The call protocol's fixtures replayed on both phones' engine cores (36 fixtures, 61 windows, the
  10 shell windows among them): a group's call (its picker, an ask to join, its ring
  `meeting-invite`) is the page's, no shell window takes part in one yet. Android's unit tests name
  the fixtures and vectors they read as inputs: a changed fixture runs them again (Gradle had taken
  them as up to date, so the five group-call fixtures and the AI manifest's web fields had not run).
- Fixed, the Android AI kit: the models' manifest refuses the web kit's own fields as the contract
  and the iPhone kit do (a context under 512 tokens, first words that are no target-language token,
  pairs, a desktop or GPU buffer need, an upstream without its revision, an attribution or changes
  that are no one-line notice).
