# Changelog

## 0.28.0 - 2026-12-25

The service, the web kits (the client, the engine) and both phone kits. The service first; older kits and an older service go on
as before with each other. A phone's calls through the relay go on past an hour with a new build of its app. A new
collection, `msgdevices`; two new settings, both optional. Make one backup with this version before the next drill.

- Fixed: the first messages after somebody, or a new device of theirs, was let into a chat could stay closed there until
  their sender came back, if the page ended or the connection fell at that moment. The service now keeps a welcome until the device
  says that it has joined (`mls:welcomes`' `done`).
- Fixed: a device that joined a chat by itself and lost the answer took nothing of the others' until its next start.
- Fixed: a device that joined a chat again (the repair of a group it could not follow) and whose page ended or line fell at that
  moment could read and send nothing there any more, at every start, or was out of the chat until somebody opened it, without a
  word. It now finds out by itself, and asks for what it missed. Devices left so by 0.27.1 and before come out of it at their
  first start with this version.
- Fixed: a device let into a chat that had to join it again before it had taken its first message missed what was said in between,
  without a word.
- Fixed: a message that began to wait for its key before the page had named its chat to the engine was never asked for.
- Fixed: a welcome that crashes the core is tried four times, not for 90 days; then the device joins by itself.
- Fixed: a message that began to wait for its key while the device was putting a page into the backup was looked for there a minute
  or more late, and the backup said "done" meanwhile; a device signed out says no state of its backup any more.
- After a restore of the service from an older backup, a device that had seen a later change of a chat's group joins it again as
  it sends, where it could send nothing more. Messages under numbers a device had already passed are still not shown there.
- Fixed: a message that fails as its device comes into a chat no longer takes the ones after it with it; nor does an entry
  the device's store refuses, or one that cannot be tried again in a group whose join was not confirmed.
- Added: counters of what became of messages on their readers' devices, a tenant at a time: `comms_msg_became_total` (`result`:
  opened, waited, asked, answered, lost) and `comms_msg_stood_total`. A device tells numbers alone, of no conversation
  (`msg:device`). The service keeps each device's kit version, when it last said so and its last failure (a name, a code, a script
  line) for a month, and forgets them with the account.
- `enigmals-deploy.sh trace` says of each device its kit's version, when it was last heard, what stood still there, and whether it
  was there and did not take what it lacks.
- Fixed: a picture gets through a poor line and a busy moment: it is made smaller before it is sealed (`original` keeps it as it
  is), watched by its progress, tried three times, and the reason is said when it fails. The service reserves an upload's
  bytes and frees those of one that stalls or comes too slowly to be done in its ticket's 10 minutes; one person's take 26 MB
  of a copy's 60 at most, one that waits for room holds up no other tenant's, and the bytes of one cut off count in the
  person's budgets.
- Fixed: a call through Cloudflare's relay goes on past an hour (web, Android, iPhone; the phones with a new build). A
  phone that could not renew its call's session asks again within a minute, until the call ends.
- Fixed: a ring's push, and its end, go again when Apple or Google cannot be reached or is busy; never a double ring.
- Fixed: the socket comes back after a token refresh that failed for a moment; a refusal still ends it. In a
  call it is tried for as long as the call lasts, after waits that grow to 10 to 15 seconds.
- Fixed: a drill of the backup that finds a dump not whole, not there or older than 48 hours fails and alerts
  (`ENIGMALS_ALERT_COMMAND`). Added: `enigmals-deploy.sh files size|copy|restore`, the sealed files' copy (`ENIGMALS_BACKUP_FILES`).
  The dump goes to restic before that copy, and what fails is told at the end, the rest done. A drill counts every document
  against the dump's own account and checks the file's sha256; neither hashes the live database, which would have kept
  everybody's writes waiting (`counts` still does: by hand, with the copies stopped).
  `files restore` leaves out a file deleted since the copy: one the restored database has no record of.
- Added: a session without calls. A host signs its call token with `calls: false`: messages go on, and every call is refused with
  `calls_held` until a token without it (`client.connection.renew()`). The person's other sessions keep theirs. Host interface 2.9.
- Added: CI rebuilds the WebAssembly core and compares it with the committed file.
- The chat list's note about a backup that is not open on this device has "Not now", which puts it off for two weeks, and is
  shown only 10 seconds after the device is ready: on a device just linked the key comes over a moment later.
- Security: an invitation and a recovery link of the console open nothing once their maker could not make them any more (an
  owner removed or lowered, an operator removed, an account disabled). They stayed good for as long as they last, 72 hours
  and 30 minutes, so an owner taken out could come back as an owner under any e-mail.
- Security: reports (`msg:report`) have a budget of their own, 10 a minute and 30 an hour for a person. Counted as pages of
  history, 120 a minute, one person could have the service open and keep some 430 MB a minute.
- Performance: the key packages of a claim (`mls:claim`) are taken ten devices at a time instead of one after the other: for
  60 devices 24 ms instead of 71 (measured with a database on the same machine).
- Console: a button pressed again before its answer came does nothing (it made a second link, ended the passkey's question of
  the first press, or sent a recovery code twice), and the page says "One moment…" while an answer is waited for.
- Web kit's screens: a screen reader hears that a message was edited: the row's name, which stands for all that is in it, left
  it out.
