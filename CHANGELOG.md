# Changelog

## 0.24.2 - 2026-12-20

The service goes out before the kits: a device signed out from afar can ask it without a session then. Everything
else works with the service of 0.24.1.

- Fixed, the engine: somebody who opened a new chat and left or reloaded the page before the service had answered
  (a moment, on most lines) could read nothing that the others wrote there, on that device and for good. Their own
  messages went out, so nobody saw it. The same came of a connection that fell just as the device renewed its keys
  in a chat or added somebody's device. A device now looks in the chat's log for what became of such a step. In
  every version so far.
- Chats already left so repair themselves at the next start, and their messages are tried again. What is older than
  the last two changes of the chat's keys opens only where another device of the person has it (through the
  backup); else the chat says "This message can no longer be opened on this device".
- Added, the engine: three entries in a row that do not open are told as `standing` (the failure's code
  `unopened`), and in a chat of up to 20 people the device joins the group again, once an hour at most.
- Fixed, the engine: an edit, a reaction or a key share that does not open is no longer handed to the page, where
  some apps showed it as a message that waits.
- Added, the service and the web kit: a device that was signed out from afar (taken off the list, suspended by the
  host, or with its account deleted) forgets its store, its keys and the iPhone's Keychain items the next time its
  page or app opens, with no session: `forgetSignedOut` and `forgetDevice` of `keys/engine/store/forget.js`. The
  device asks by its own key (`POST /v1/keys/standing`); one that leaves a list, or whose account is deleted, is
  known by a hash for a year (`kdgone`). A directory restored from a backup wipes nobody. Give `signedIn`, who is
  signed in now: theirs is never touched. With a service before 0.24.2 nothing is forgotten so, and nothing breaks.
- To know: `devices/suspend` deletes what that device holds, for good, also where the person signs in there again
  (`docs/reference/keys-host.md`). The engine has done so at its start since before; a page can now without a session.
- Added, the web kit: `client.devices.leaving()` says what a sign-out on this device would lose, with a connection
  or without one. The ready-made screens have `<enigmals-sign-out>` for it, in every language and tone.
- Changed, the web kit and the screens: a message sent before its chat is open is kept as it is and sent once the
  chat is open, in the order written (`thread.send` answered `unavailable` until now). The screens' composer kept
  the words in the field, where the next ones joined them.
- Changed, the screens: a picture opened on a phone held sideways has nearly the whole height; its buttons stand
  beside it.
- Fixed, the web kit: "the start failed (unavailable); try 1 of 5" is no longer told of a start that was only
  quicker than the connection. Nothing was wrong then: the connection starts the engine itself.
