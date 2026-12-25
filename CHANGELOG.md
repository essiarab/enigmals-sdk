# Changelog

## 0.29.1 - 2026-12-25

The web kit alone (the client, the engine, the screens). It works with every service it worked with before.

- Fixed: an app opened again after minutes in a phone's background said "You are offline" with the line up, and what was
  written meanwhile came up to a minute later. A phone stops a page's timers, and the next try to connect was one of them.
  Shown again without its connection, a page now connects at once.
- Fixed: a connection that died while the page was away, and still counts as open, is found out within 4 seconds of the page
  being shown, and made anew. It took up to 45. Looking away for a moment costs nothing, as before.
- Fixed: a chat's next steps waited up to 15 seconds for answers to what was asked on a connection that had fallen.
- Changed: the list and a chat say "Connecting…" while a try is under way for longer than a second, and "You are offline" once one
  failed, or where the browser says that there is no network. In every language. For pages of your own:
  `client.connection.connecting()`, the event `connecting`, and `connecting` in the connection's state, which was true at the first start alone.
- Fixed: a device says again how far it is and which version it runs where that was not taken the first time, and
  after it joined a chat by itself. It could look as if it were behind, or as if it had never said anything.
