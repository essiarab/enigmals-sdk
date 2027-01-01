# Changelog

## 0.31.1 - 2026-12-27

The service and the web kit. Nothing to set, no new collection and no index; the way back to 0.31.0 is a plain `rollback`. Every kit and host of before goes on
with the new service, and the new kit with the old one. The service first where a page says `eraseOldEdits`: only this one holds a device to what it may erase.

- Added: a host may have what old deletions left behind cleared. Until 0.30.0 a deleted message went from the service, but the versions its edits had made stayed there, sealed, for
  the people of the chat alone to read. With `eraseOldEdits: true` in `createClient`'s `engine`, each person's own device has the service erase them. **It is for good, for everybody, and cannot be
  undone**; without it nothing changes. A device asks only about messages its person deleted themselves, ten a minute at most, goes on after a reload, and looks again at each start, for older messages may reach it later; what no device of the person's holds or can open stays. The service refuses anything but a quiet entry of
  the same person's, written after a message of theirs that is erased already (`msg:redact` with `of`). The event `old-edits` says how many went, and `diagnostic` has a line once a device has looked through what it holds.
- Fixed: a device's index of a message's edits is taken as a hint of where to look, and only an entry that names that very message counts as its edit. A row that pointed elsewhere could have had the edit of a message that is
  still there erased as another one was deleted.
- Fixed: a device signed out from elsewhere kept its keys for as long as its clock was more than five minutes wrong: `forgetSignedOut` had no answer. It signs a random value of the key directory's in the place of its
  time, as at its hello since 0.31.0. Needs the new service and the new kit.
- Changed: `@essiarab/enigmals-web/react` no longer brings the whole rooms' kit with it (the relayed media's client, the encryption, the recorder), but the few parts its hooks use: about 15 KB (gzip) less before
  anybody is signed in, for an app that loads the client with `import()`.
