# Changelog

## 0.22.5 - 2026-12-14

- Fixed, the web kit's small meetings: a person who comes back from a new window (a reload) is seen
  again at once by everyone. Where the person who stayed had offered the first link and has the
  smaller id, the returning person's offer was dropped, and the two were without each other for 6 to
  7 seconds. A restart of the old window's link, reaching the new window while its own first offer
  was being made, no longer takes that offer's place. A first offer sent again after a lost
  connection now says its codecs (`codec` on a `restart` of `meeting-signal`, which the service
  already passed on), so the two are told apart. With an older web kit on the other side a return can
  still take a few seconds.
