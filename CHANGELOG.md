# Changelog

## 0.35.0 - 2027-01-01

- Added, in the service: a key log (`docs/design/key-log.md`), a private record of every key list its key directory hands out, which only grows. **On for every tenant**, with nothing to set; `KEY_LOG_OFF` switches it off for a tenant or for all (deploy/README.md, "The key log").
  Three new collections, and one small index on the directory's people, which the service makes at its start. The way back to 0.34.0 is a plain `rollback`.
- Added, in the web kit: each device checks the log by itself: that it only grew, that nobody put a key in it under its person's name, that it has the same keys of the contacts as the device, and, inside the encrypted messages, that the contacts see the same log.
  What does not fit is a warning, and blocks nothing: the event `key-log`, `log` in `client.encryption`, `log` in `controllers.securityCode()`; `client.devices.keyLogSeen()` and `controllers.encryption().logSeen()` put it away. The checks are a file of their own
  (102 KB compressed), loaded only where the service has a log. The service goes first; an older one, or one without a log, changes nothing.
- Added, in both phone kits and the web kit: the page checks the keys a phone's app relied on for the calls it took. The app hands its page marks of them, which name nobody, and another key than the page's own is a warning there. On Android `CallKeyLink.fragment` carries them
  beside the call key, on the iPhone the plugin method `callPins`; an app with a web view of its own gives `createShell({ callPins })` what `NativePairing.callPins` answers. The web kit goes before the phone apps: a page of 0.34.0 leaves the new part in its address. An app of 0.34.0 goes on as it is, its calls unchecked by the page.
- For an app with screens of its own: it has to show `log.warnings` itself (docs/quickstart/web.md); the ready-made list does.
- Added, in the web kit and both phone kits: a call link's guest can also check a call that its maker takes in their phone's app (`docs/design/e2ee.md` 4.1.4). A page of the maker's says with the account key that the phone's call key may sign for guests, for 30 days at a time, and the phone sends the guest that word with its signature.
  The guest learns no name and no device id. An app does nothing for it: it needs `client.native.signCalls` as before, and `ownerKey` in the link's address. The service goes first. With an older service, web kit or phone kit, the guest's page says `unchecked` as before.
- Added, in the service: the key directory keeps that word (`id:guests`), and answers it to the person alone.
- Changed, in both phone kits: `CallIdentity` has `signForGuest`, which answers nothing by default. An app with an identity of its own needs no change.
- Fixed, in the service: a connection's typing signs are remembered for its latest 16 conversations only, so one that names ever other conversations no longer fills the service's memory.
- Changed, in the service: a message's notifications read only the members who set their own, not every member of the group (a small new index, which the service makes at its start), and a message without files is erased with one database query less.
- Changed, in the web kit: after a restore, on a new device or after a long absence, the search index no longer slows down with the square of the number of messages, and the chat list does less work at each event while a long chat is open.
- Fixed, in the console: "Edit" of an app goes to the form it opens.
