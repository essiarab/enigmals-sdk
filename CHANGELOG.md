# Changelog

## 0.27.1 - 2026-12-25

The web kits (the client, the engine). The service and both phone kits have no change of their own. An app needs the new
web kit in its pages, no new app version.

- Fixed: on an iPhone (and in Safari) a chat could stop for good at one message that did not open: nothing the others wrote
  after it was shown there, at any later start, while the person's own messages went out. Since 0.24.5 the engine did not
  know the core's refusals there, as Safari takes them from a second run of the worker's file (WebKit 324459). A device
  that stopped goes on by itself at its first start with this version, and reads what came meanwhile.
- Fixed: whatever fails on one entry ends nothing but that entry. It waits with its cause, its sender's device is asked for
  its key, and those after it are taken.
- Fixed: a device that opens nothing any more in a chat joins it again also when it is opened for one or two messages at a
  time: they are counted across starts.
- Changed: a message that its sender's device could not give says so ("Ask Ben to send it again"), on each device of the
  person, instead of naming another device of theirs that has it no more than this one.
