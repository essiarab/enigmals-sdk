# Changelog

## 0.25.2 - 2026-12-23

The web kit alone (the engine and the screens). Nothing to set up; the service is that of 0.25.1, unchanged.

- Fixed, the engine: a message that came to a device and could not be opened there stayed so for good, though the device
  that sent it still holds its key: after 0.24.5 what Safari's two engines had locked stayed locked. The device now asks
  the sender's device for the key by itself, and that one answers by itself, of the last 30 days. Both need this
  version; the answer comes as the app is open on the sender's device. A device is given nothing but what was sealed
  for it before, judged by the group's own members and never by what the service or a commit says of them; what is older
  than a device's joining a chat still comes from the person's own devices and their backup alone. The rules, what the
  others in the chat and the service see of it, and what it cannot do: `docs/design/e2ee.md` 3.4.
- For what was locked before this version the sender's device has no such notes. It gives a message where it had opened
  something that very device wrote before it (a message or a reaction, within the 30 days and since 0.24.0); else the
  message says that the sender can send it again. So a device that wrote only midway gets what came from there on, and
  one that only read gets little back.
- Fixed, the engine: a device that joined a chat's group again by itself lost what had come meanwhile without a trace.
  It is fetched now, a thousand entries at once and the rest a minute later, and its keys are asked for like any
  other's.
- Added: a message that waits says so: `awaits` is `asked` while its key is being fetched ("This message is being
  fetched from {name}'s device."), and `again` once nobody could give it ("This message could not be fetched. Ask {name}
  to send it again."), with the words `chat.waiting.asked` and `chat.waiting.again` in every language. An app that draws
  its messages itself and does not know the two shows its general text for a message that waits.
- Known: a page still on 0.23.0 to 0.24.1 shows an ask meant for its person, and an answer, as one line that cannot be
  read (a page of 0.24.2 or later shows nothing).
