# Changelog

## 0.24.3 - 2026-12-20

The service goes out before the kits: an old device in a group is known as such by its answer. A kit with an older
service warns of one as before.

- Fixed, the engine: "A device that could not be confirmed was removed from this chat" is no longer said of a phone
  that somebody signed out of, removed or replaced, and that was only still in the group. No device can take itself
  out of a group: the next member who is there does it, and in a small family that is often the person's own new
  phone, which then found the old one. It is removed without a word now. The warning is for a device that its person
  never had. The difference is proven, by the signatures of the person's own keys, not believed.
- Added, the service: the key directory keeps the certificate and the group keys of a device that leaves a person's
  list, for a year, forty a person at most, and gives them to a device that asks about it by its id (`id:past`).
  They are in `users/export` (`was`) and go with the account. Devices that left before this release are not known
  so: a chat in which one is still found warns once more.
- Fixed, the engine: what somebody wrote from a device they have signed out of since could not be shown on a phone
  that had been away. It is shown now, but for a device they reported lost. Each such message says "From a device Liam
  has signed out of", in every language and tone: that it was written before is the service's word. An app that draws
  messages itself finds it in the record, `formerDevice: true`, and should say so too.
- Fixed, the engine: an iPhone whose app lost its store and kept its key could send nothing in its chats
  (`uncertified`) until somebody else removed its earlier self.
- Fixed, the service: the "read" mark did not reach the sender where the reader's device had joined the chat's group
  by itself, or shared its keys, just before. The group's housekeeping counted as having read everything, told nobody,
  and cleared the unread count of what the person had not seen.
- Fixed, the web kit: a read that the service did not take (no answer, too many at once) is told again by itself,
  after 5 seconds, 30 seconds and then every 2 minutes, and as the connection is back. Until now never.
- Changed, the web kit: whoever writes has read what stands before it, at once, and not only after a sync.
- Fixed, the engine: the backup's state is no longer `behind` or `missing` because of an edit or a reaction that
  waits for its key. Its key is still fetched.
- Fixed, the engine: a device signed out from afar, on which the person signs in again, begins as a new device at once.
  It stayed `removed` until the page was loaded again.
- Changed, the engine: somebody whose messages nobody can open makes each device join the group again once, then not
  again for a day, a week, a month (a week at the longest in a chat of two). It was once an hour.
- Added, the host interface 2.8: `unsaid: true` in the `presence` answer has nothing said of the people the host does
  not show, in place of "offline".
