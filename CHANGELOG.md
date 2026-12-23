# Changelog

## 0.25.0 - 2026-12-23

The service and the web kits (the client, the engine, the screens). The Android and iPhone kits have no change of
their own. A tenant has to do nothing but take the versions, in any order: a 0.24 kit works with this service, and
this kit with a 0.24 service, each without what the other half brings. The service first is the better order.

- Fixed, the service: a chat its app had closed (`closed: true`) could not be opened again after the page was loaded
  anew: `conv:open` answered `refused` to its own members. Those who read it before read it now, and can still not
  write in it (`sendable: false`), as long as the host answers `allow: false`. A host that wants nobody to read a chat
  any longer takes its members out, or removes it.
- Changed, the service: reading a closed chat is told to nobody but the reader's own devices. The others see the read
  mark where it was as the chat was closed, and the host gets no `conversation.read`: after a block, neither side
  learns when the other looks.
- Fixed: a chat its app removed whole stayed in the list of a page that was open, and of one that came back later. The
  service says so now, at once (the new event `conv:gone`) and in the first answer of `msg:sync` (`total`, how many
  conversations there are). A kit before 0.25.0 ignores both and shows the chat until its next start.
- Fixed, the engine: with the app open in two tabs, the one left after the first was closed no longer showed what
  arrived until it was loaded again. It starts the engine itself, once, and catches up.
- Fixed, the screens: the sender's own new picture and voice message are shown complete at once. A voice message
  tapped while it still loads plays as soon as it can. A chat without messages shows no date instead of
  "1 January 1970".
- Added: what somebody writes without a connection is no longer lost when the app closes before the connection is back.
  It is kept on that device alone, sealed as everything else there, is shown as waiting at the next start, and is sent
  in the order it was written, once, before anything written since in that chat. It can be taken back, and is not sent
  then; if it had left after all, it is deleted for everyone, also after a restart. The row above the field says so:
  "You are offline. This is sent once {app} is open and connected again." Files are kept only once they were sent up,
  and their row says as before that the app has to stay open. Signing out removes what waits.
- Such a message is not sent by itself, but shown as not sent, with "Send again" and "Discard": where
  somebody is in the chat who was not when it was written, somebody who only reads along too (`new_people`: "Somebody
  new is in this chat."); where the chat was removed and started again (`new_chat`: "This chat was started again.");
  and at a start more than 24 hours after it was written, or where the device did not know yet who is in the chat
  (`written_before`: "Not sent. Written: {when}."). An app that draws its chats itself says these three codes, best
  with its own words, and has all of it with `chat.send`; one that holds messages back on its own calls the new
  `chat.keep(content, { to })` and sends with the `clientId` it answers.
  To know: an app opened without a connection does not know who is in its chats. What is written then, with the app
  left open, is sent as the connection comes, also where somebody joined the chat meanwhile.
- Fixed, the engine: a message that got no answer from the service, and was sent all the same, is known again by the
  next start of the engine, and not shown as not sent beside itself.
- Added, the screens: `<enigmals-group>` takes `people` with `group: null`: the ids picked beforehand for a new group.
- Added, the screens: `ports.save(name, file)`: an app saves a chat's file itself. Meant for the web view of a phone's
  app, which has no downloads. `name` is a file's name alone, whatever its sender called it: no folder, no control
  character. Without `save`, all is as before.
- Added, the host interface 2.8: `status` answers `messaging: { filesDoor }`, the address this tenant's pages send files
  to, or `null` where the operator has set none: no file can be sent then. An app's own check of its setup can say so.
