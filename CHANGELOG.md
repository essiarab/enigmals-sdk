# Changelog

## 0.24.1 - 2026-12-20

All of 0.24.0, whose npm packages and Swift package never came out, and what is below. The service goes out
before the kits: linking a device again after a try that ended, and a new device of many chats, need it
(the service of 0.24.0 is enough; without the one of 0.24.1 a restored device looks for what came late three
times in 45 seconds and at each start, instead of being told). The Android kit is 0.24.0's but for its number.

- Fixed, the engine: a device restored from the backup gets the messages of the last moments before the
  restore too, and those written until it is in the chat. The person's other devices put their newest keys in
  at once as a new device appears, and the new one takes what they add. Until now these messages said
  "Waiting for this message" for good, or were missing without a word, while the backup said that it was done.
  A device restored before this release gets them at its next start, if another device still has them.
- Changed, the backup: its state is no longer `done` while messages wait for a key. `behind`: another device
  of the person may still have them, and they come once it is online; `missing`: no other device has them. The
  screens say both, in the settings and at each message (`awaits`: `device`), in every language.
- Added, the service: `vault:changed` tells a person's own devices that a key page of their backup was put.
- Fixed, the web kit: in a group above 50 people, a person's new device can join by itself again after the
  others renewed their keys. The service asks a member's page for the group's information then, and no page
  handed that to its engine: the new device could neither read nor write there (`stale_epoch`) until
  somebody's device added it.
- Fixed, the engine: two chats that began at once with the same new contact could both stop for a minute, about
  once in some hundred such pairs, and a first message could stay unreadable for good. The person's list was asked for twice
  in one instant and kept as nothing; what failed over it was counted as done. Since 0.23.0.
- Fixed, the engine: a key share this device owes somebody (the messages sent before their first device came) is
  kept until it is made: through a failed step, a connection that falls, a page that closes. Chats whose share
  was lost since 0.23.0 get it at the sender's next start. Somebody who had published no key package as they
  were claimed is claimed again: as the service asks, as the connection is back, at the next start.
- Security, the engine: somebody removed from a group and let in again, while the keys for their first join were
  on the way to them, no longer gets keys of messages from before they came back.
- Added, the engine: a chat that stands still is begun again by itself, and where that does not help the engine
  whole, a few times with growing waits. Nothing is sent twice, and messages keep the order they were written
  in. The client says each time what stood: the event `standing`, and a `diagnostic` line of the code
  `standing`, with no id and no word in them.
- Fixed, the engine: a message sent again by its own id, which the service had already, no longer replaces the
  key this device and the backup keep for it by one that does not open it.
- Fixed, the engine: a device that signs out first makes the key shares it owes. What was under way as it signed
  out is no longer written into the emptied browser, where the next sign-in could not read it, nor into the
  iPhone's Keychain.
- Changed, the engine: a sign-out wipes the device after five seconds at the latest, also on a line that answers
  nothing (until now some 30 seconds). The device is taken off the list later where the line comes back in time.

- Added, messaging's host interface 2.7: a member of a roster may be `quiet: true`, one who reads along (a
  child's parent). How far they read, when, and that they type are told to nobody but their own devices;
  without your server's word they are not notified. An older service ignores the field, an older web kit
  shows such a member as one who has not read yet.
- Security, the key directory: your server's permission to start a person's keys anew
  (`identity/reset`) ends after 30 minutes, and when you sign the person out. A permission given before
  this release is over: the person asks again.
- Added, the web kit: the client's event `closed`, told as `client.close()` is done.
- Added, the web kit: controllers, framework-free, of what its React hooks hold; the hooks are as they
  were.
- Added, the web kit: a verified mark is given for the security code that was compared
  (`markVerified(user, on, code)`; in React `useDevices` too), and a recovery code is kept only once its
  words were typed.
- Added, the web kit: the keys a device held before its backup was turned on go into it too, and a large
  backup comes back in portions, the newest first. Both go on in the background, also after the page was
  closed; the backup's `fill` says how far they are. A backup of an older kit gets what it lacks
  the next time its device is open.
- Changed, a security code's picture: it says whose it is, so one's own picture, or a photo of it, never
  counts as the other person's. Kits before 0.24.0 cannot check the new picture, nor this one theirs: two
  people on different versions compare the digits, and are told so. A host that draws its own pages shows
  `codeShown(user)`'s picture and gives what it scanned to `scanned(user, text)`.
- Changed, the web kit: several tabs of one person share one engine. Where the tab that runs it still has
  an older kit, what that kit cannot do is refused with the code `other_tab`, and nobody is marked: that
  tab is to be closed or loaded again.
- Security, the engine: "the security code of X changed" is said in the chat on every device of everyone
  else. Until now it was said only where a message X had never read was shared again, and in a group
  above 20 on one device alone: a contact's new keys could go unsaid.
- Fixed, the web kit: a conversation that someone begins while a page shows the list appears in it, where
  it came only with the next connection.
- Fixed, the engine: a message that leaves in the moment a connection comes back is sent, where it could
  fail as not sent.
- Fixed, the engine: where the network changed while its files loaded, it never started and the page
  showed no message until it was opened again; it is started again by itself.
- Fixed, the engine: a restore from the backup that was cut short at any call brings every message and mark
  when it goes on, and the backup never says "done" before; a device that a restore of 0.23.6 left half
  way gets what is missing at its first start.
- Fixed, the service and the engine: a person has 30 key asks a minute, over all their devices, and one
  refused past them was never made again. A contact's new device could then stay out of a chat: it got no
  message, and nobody was told that the security code changed. The budget is 300 a minute, what is claimed
  of others counted apart (60), and an engine that is refused asks again by itself.
- Fixed, the engine: the first message between two new devices is read, and one that was on its way as
  somebody joined is shared with them: nothing from before they came, nor from while they were out.
- Security, the engine: in every chat, the keys one person is given again are for that person alone. Until
  now, in a chat of up to 20 people, everyone in it could read in such an entry the keys of messages from
  before they came; the service never gave them those messages. A page older than 0.23.0 shows such an
  entry for somebody else as a deleted message.
- Fixed, the web kit: a line of the device's own ("the security code of X changed") no longer takes the
  place of another line of the same moment, nor another the place of it.
- Fixed, the service: a new device may link again on the same connection, with the digits in place of the
  picture or after a try that ended; the try before ends with it.
- Fixed, the engine and the web kit: a device that was just linked says at once that the backup is open on it.
  A host that draws its own pages has these fixes by taking this version.
- Security, the web kit's hooks: a component that stays on the page while one person signs out and
  another signs in shows nothing of the one before (`useBackup`'s recovery words, `useSearch`,
  `useDevices`, `useGifs`, `useReads`). A host that takes such components away at the sign-out was
  never affected.
- Security, the console: a form open in one tab is not sent in the session of someone else who signed in
  in another; it can be continued after signing in again.
- Changed, the console: a press that finds what was shown once gone does nothing else, and a screen
  reader's presses count as being at the page. A month of use, or a filter of the audit log, that cannot
  be read says so.
- Changed, the documentation: a wide table or code block is named after its heading, and only wide ones
  are stops of the Tab key.
