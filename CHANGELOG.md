# Changelog

## 0.28.1 - 2026-12-25

The web kit alone (the client).

- Fixed: after a page was loaded again, a list's row stayed without its last line until the chat was opened, where a line of
  the app's (a member added, a setting changed) had come after the newest message. The row read one record of the device's, and
  that one was the app's line. It now reads on to the newest message the device opened. No message was lost: each was
  in its chat. Older than 0.28.0, back to the first version of the client.
