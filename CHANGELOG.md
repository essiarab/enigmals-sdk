# Changelog

## 0.22.3 - 2026-12-14

- Fixed, the web kit: sending a chat message failed in every browser from 0.22.0 to 0.22.2
  ("Illegal invocation"): the engine's search index, notes and their sync held the browser's timers
  as an object's own methods, which a browser refuses (Node does not, so no test saw it). The
  engine's five modules that did, and the conversations' driver, share one pair of timers now, and a
  test plays a browser's. Use 0.22.3 instead of 0.22.0, 0.22.1 or 0.22.2.
