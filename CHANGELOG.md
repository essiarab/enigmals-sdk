# Changelog

## 0.24.5 - 2026-12-23

The web kit alone: the service, the Android kit and the iPhone kit are those of 0.24.4, unchanged.

- Fixed, the engine: on iPhones and in Safari two engines could run as one device, and messages in a chat became
  "This message can no longer be opened on this device" on both sides. Safari runs a worker's file a second time when
  a part loaded later imports it back (WebKit bug 324459), as the builds of common bundlers do. One engine runs in a
  worker now, however often its file does. A chat this happened to mends itself: what is written once both have the new kit opens
  again; what is locked already stays so where no other device or backup has it.
