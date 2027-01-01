# Changelog

## 0.31.0 - 2026-12-27

The service, the web kits and both phone kits. Nothing to set, no new collection and no index; the way back to 0.30.0 is a plain `rollback`. Every kit and
host of before goes on with the new service, and the new kits with the old one. **0.32.0 is to be deployed only from this release, not straight from 0.30.0** (`deploy/README.md`).

- Added: a device whose clock is wrong by up to 50 minutes can use its encrypted chats. The key directory took a device's proof only within five minutes of
  its own time, so that nothing could be sent or read, and nobody was told why. It now gives such a device a random value to sign, good once and for a
  minute, in the place of its time. By how much the clock is wrong is in `clock` of the identity's state, for a page of your own to say. Further off a device stays out as before, with
  `clock` said. Needs the new service and the new web kit; the iPhone's own reading of the backup does not take part yet.
- Changed: linking a device with a very long history no longer ends after five minutes while its keys are still coming. Each part gives it five minutes again, half an hour
  in all at most. Needs the new service, and the new kit on both devices.
- Changed: `@essiarab/enigmals-web/react` no longer brings the whole client with it: the provider and five chat hooks are 9.8 KB (gzip) where they were 53.4. To gain from it, load the
  client with `import()` where nobody is signed in yet.
- Changed: a big group and a long history cost the service less. A new context of a group of more than 50 is told beside one member's row, where the whole roster went to everyone; `users/export` is
  written as it is read, 200 entries at a time, the same JSON as before (**where a later page cannot be read, the connection is cut: take only an answer that is whole**); a credential is checked in one read.
- Fixed: a group waited for good for the removal of a device that was in no list and had no place in the group's keys: every message was refused with `commit_needed`. A member's
  device now says so in a commit that changes nobody, and the group goes on. Nobody who is in the chat can be removed by it. Needs the new service, and the new web kit on
  one member's device; the others may be older.
- Fixed: a group that had lost a commit had its whole log read again for every message it refused. Each copy of the service reads it once a minute at most.
- Fixed, iPhone: a call ended when its token ran out in the moment the service or its store was away. It goes on with the token it has, or tries again; only a session refused for good ends it.
- Fixed, Android: Decline on a ring's notification was said once, and without a connection in that moment the caller went on hearing it ring. It is said again, for the few seconds Android gives it.
- Changed: ws 8.23.4 everywhere in the service and its tests; the advisory against older ones (too many pongs fill the memory) applies to nothing here any more.
