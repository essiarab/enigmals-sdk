# Changelog

## 0.29.2 - 2026-12-25

The web kit alone (the client, the engine, the screens). It works with every service it worked with before, and `entries.hidden` changes nothing for an app that does not set it.

- Added: an app can keep its own notes out of sight. `entries.hidden({ conversation, message })` is asked of each note the app
  left in a chat (`t: 'note'`), those sent before included, and never of what people wrote. A hidden one has no line, day,
  divider, quote or search result; the list shows the newest line that is not hidden, and no unread count has it. Where nothing else
  is unread it is marked as read, so the person's other devices agree. For pages of your own: `client.messaging.hide(rule)`, and
  `hidden: true` on a thread's records.
- Added: `client.conversations.appNotes(key, k)` reads an app's own notes with the chat closed, newest first, and says
  whether everything was looked at (`complete`) and whether the first is surely the newest (`newest`).
- Fixed: somebody asked into a group and taken out before they answered had an error in the page, and once asked in
  again their device could be late in reading the group.
