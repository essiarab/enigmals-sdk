# Changelog

## 0.30.0 - 2026-12-27

The service, the host kit and the web kits. Messaging's host interface 2.12. Nothing to set (the call screens are a tag of their own), no new collection and no index; the way back to
0.29.0 is a plain `rollback` (`deploy/README.md`). Every kit and host of 0.27 to 0.29.2 goes on with the new service, and the new kits with the old one.

- Added: files on their way are kept on the device, sealed like everything else there, from the moment they are sent until the
  service has their message. A photo sent right before the phone was locked never went when the page was gone before it was up. Now
  the next start sends it, once, by the id it had from the beginning. One of more than a day ago, or for a chat
  that somebody new is in, waits for the person's word as words do. At most 100 MB and 50 messages are kept, for 7 days; what has
  no room goes from the page as before, and its row says to leave the app open. The chat shows what an earlier page left, with
  Try again and Do not send, and asks the service first whether an old one had left. For pages of your own: `client.waitingFiles`, `chat.keepFiles`, and `sendFiles` with its `clientId`.
- Added: a start without a connection shows the person's chats. The list, the names and pictures the app gave, the groups and the
  last lines of each chat are there to read, and what is written then waits and goes once there is a connection, after a look at who is in the chat
  by then. The screens say plainly that there is no connection, and a message that waits for one says so instead of "Not sent". The newest
  200 chats are kept, sealed on the device; signing out erases them with everything else, and a device removed from another one erases them the next time it connects. A device that
  had no connection for 30 days shows none of it until it has one, and neither does a page whose person the app's server refused. An app that
  wants none of it says `offline: false` to `createClient`, which also deletes the list that was kept. Your page itself has to open without a
  connection for a person to see any of it. For pages of your own: `waits: true` on a pending message that goes by itself.
- Added: `answer({ camera: false })` of the call engine answers a video call with the voice alone. `@essiarab/enigmals-web/calls/media` also has
  `playThrough`, `switchesApps` and `watchReturn`, for call pages without React. `withdrawAsk()` gives up an ask to join a group's call.
- Changed: files whose connection breaks on the way up wait for the next one and go on by themselves; what is up already is not sent again.
- Changed: `discard`, "Discard" and "Do not send" never delete a message that had reached the service after all. It is shown as sent, and the person may
  delete it. Since 0.25.0 it was deleted for everyone, although others may have read it for days.
- Changed: a message whose files the service held no longer, after more than an hour without a connection, failed with `file_invalid`. Its files go up once more by themselves.
- Changed: a picture that could not be fetched for want of a connection is fetched as one comes; nobody has to press it.
- Fixed: a browser that has no place for a device's keys (an iPhone, iPad or Mac in Lockdown Mode, which has no IndexedDB, Web Locks or
  FileReader; Safari before 15.4) took the whole page down: the engine's start threw. Nothing throws now, no engine is started, no key is
  touched and nothing is sent. `client.encryption.getState().problem` is `unsupported`, a call to the engine or a message rejects or fails with the same
  code, and the screens say why in one line, in every language. The connection, the chats' rows, people and calls go on. A store that is slow or blocked is
  not taken for a missing one.
- Changed: the dot of somebody offline is a hollow ring, so that it differs from online in its shape and not by colour alone, as away and busy do. Its colour,
  `--els-presence-offline`, is a neutral grey (`#808080`) where it was that of soft text, which read as online in a theme whose soft text is greenish. A theme that sets it keeps its own.
- Fixed: somebody let in again into a chat that was closed afterwards read "You are no longer in this chat". They read that it is closed.
- Added: each chat with somebody who reset their keys says, on everyone's devices, as their new device comes into it: "Ben has set up a new
  device after a reset. The security code changed." One line a reset, in the place of "The security code of Ben changed"; a device linked by the
  person's own other device has none. Drawn from the group itself, also where the service does not mention the reset, and by a device that missed the change and joined again. Where the key directory gives no answer at that moment, or the page closes, the line is drawn at the next look, and nothing is sealed there before it. Nothing is delayed.
- Security: after a reset, what somebody had not read is shared with their new device again, and where that began was the service's word alone: one that began
  new keys in somebody's name could ask for the whole chat. The sender's device now goes by what it saw itself too (how far the person was
  told to have read, no further than it had the chat itself, and what they wrote), and gives nothing below it.
- Security: from where a newcomer may read was the service's word too: it could add somebody with a number of long ago, and be given what a device had sent before. Each device goes by its
  own place in the chat as it first hears of them; somebody who was out and is back begins again there, so that what was written meanwhile stays closed to them, also a message on its way as they
  come back. A message sent in the moment somebody new is added may stay closed to them.
- Added: somebody added later may read a chat from the beginning where the host says so (`history: true` of a member, or of a companion), as a parent added to a
  child's chats. The service's word opens nothing: each member's device asks the host's own server first, through its page (`host.history` of `createClient`),
  and says so in the chat before it gives anything, by a line no app can draw over; the others' devices and the person's own say it as something is given, and not before. A yes is for the people who were in, with the keys they had: somebody else in the group, and
  the host is asked again; new keys since the device first asked in that chat, and nothing more is given until the security code is compared. A share says inside its sealed content for whom it is.
- Added: where a member's new keys hold the past back from somebody added later, each member's chat says whom to compare the security code with, so that who can read the older
  messages, and opens the comparison; it goes by itself once compared, or once another device gave them. For a page of your own: `compare` of `useConversation` and of a thread.
- Security: whether a chat has more than 20 people is counted by those it lists. The service's `count` alone made a device that had been away give somebody new what everybody
  else had written. In a chat that really lists more than 20, a device that was away still goes by the service's word for what it had missed.
- Changed, security: in a chat of more than 20 people, one device gave a newcomer everything it held after the read position the service told. It gives what it was itself in the chat for now,
  not what it has from the person's other devices or a backup, and nobody is given anything of before they came unless the host says `history` as above. So after a reset in such a chat, unread messages of before the sharing device was linked are lost to the new device, unless its backup has them. **A host that states `from: 'start'` of somebody added later to a group of more than 20 says `history: true` too.**
- Added: a store restored from a dump counts on past every number a device may hold (`restore-db` does it by itself; `raise` for one restored
  another way), so that what is written afterwards shows on every device, those with older kits too. Both refuse while a copy or the ops role runs. A device whose group moved on after the dump joins again as it comes back.
- Changed: comparing the security code with somebody, or taking the mark back, has its effect in the chats at once, not at the next start.
- Fixed: one tenant's host being down made `/health` answer 503 for all. It answers 200 with `host: 'down'` and `hostsDown`; the metric
  `calls_host_down{tenant}` (1: it did not answer when last asked) and the log say whose, and whether it gave no answer or one the service cannot take, at most once in ten minutes.
- Fixed: a new device whose person chose the digits right after the picture had appeared was told at once that the 5 minutes were over. The key
  directory answers what one socket says at its meeting points (`dev:open`, `dev:relay`) in the order it came; at most 32 wait, and none longer than 10 seconds for the one before it.
- Hardened: messaging's and the key directory's host APIs answer a request that came through the load balancer with 404, as the calls' does; the
  id in an upload's ticket is checked before it is part of a path.
- Fixed: a device that read a chat in the moment two messages were taken could keep the later one and lose the earlier for good. A page of
  the log ends before such a gap now. A commit that was cut off left a group nobody could change; whoever comes next completes it. A message with a file that is tried again keeps
  its file, and one sent twice counts once as unread.
- Fixed: deleting a message that had been edited left the words of its last edit, sealed, in the service, and their key on the devices. They go with the message, on every device and in the service.
- Fixed: an answer that was lost cost a device its keys or its messages. Setting up, starting again and a reset take over what the key directory had kept already; the database is opened again after
  the browser closed it (Safari, long in the background); a message for later that was sent or taken back stays gone on the person's other devices; and linking a device with a long history waits for its turn instead of failing.
- Fixed: a page that was changed could send a reaction or a key that kept another person's new device from loading its history. What it sends spoils itself alone.
- Fixed: "Add someone" while the host did not answer ended the call of the two 45 seconds later. A call both hung up in the same moment was told as ended, and counted, twice.
- Fixed: a phone was asked of every tenant's host in turn, so one that was down kept the phones of all from taking a call, and each was given the others' push tokens. Its own tenant alone is asked.
- Fixed: in rooms, a person removed for good could come back through another of their tabs; one damaged room kept the others from being ended or deleted; five requests too fast stopped the HD media of all for 30 seconds.
- Fixed: a copy of the service that missed a tenant's change (a suspension, a new secret) could go on without it until its next start. A console session that was ended could be written back. A passkey with a long id can be renamed and removed.
- Fixed: the file of a deleted message stayed in storage where the storage did not answer at that moment. The hourly sweep tries again.
- Fixed: when a group's devices were read in the middle of a commit, somebody removed could stay among them, or one just added be missing, and the group refused every message for good. A list
  is kept only when every commit is in it, and one an earlier release wrote wrongly is made again by itself.
- Fixed: a message for later that the service refused could vanish with its words. It stays in the list, marked, on every device of the person's, and is not sent by itself. Where the
  device cannot note that, it is tried again a while later, not over and over at once.
- Fixed: deleting a message with very many edits goes on where it had stopped.
- Fixed, Android: Decline and Hang up work before a call has begun and while the network is away; a Decline that did not get through is said again while it rings.
- Changed: a big group costs less. Who has key packages, a tenant's counts, the sender of a message and a long search index are counted or read once; a room's page that says hello again is told alone.
- Changed: `rollback` goes back to the release that served, also after a swap that stopped. `raise`, `restore-db` and the conversions ask Docker whether a copy runs, and after a restore that was cut short
  the service does not start until `raise` has run.

**Upgrading**: a page of your own that draws the notice `code-changed` in its own words may say that a new device was set up after a reset: it is
told of nothing else any more. A page with its own drawing of notices draws `history` too (`notice.user` reads the chat from the beginning), and says `compare`.
