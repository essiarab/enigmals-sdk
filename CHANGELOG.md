# Changelog

## 0.32.0 - 2026-12-27

The service and the web kits. Nothing to set, no new collection and no index. **To be deployed only from 0.31.0 or 0.31.1, never straight from 0.30.0, and back only to 0.31**
(`deploy/README.md`). Every kit and host of before goes on with the new service, and the new kits with the old one.

- Added: the two sides of a call prove to each other that nobody is in between. Each offer and answer of a call or of a small meeting is signed by the device that made it, and
  checked before a connection takes it: a connection that was changed on its way and still carries a signature is refused. Give the call engine `identity: client.callIdentity`; its state's `security` says `verified` or
  `unchecked`, and a connection that was changed on its way ends the call with the notice `unsafe`. **The phone kits do not sign yet**, so a missing signature is `unchecked` and the call goes on
  as before, also where somebody on the way took the signature off: only `verified` says that nobody is in between. Pair rooms and the guests of a call link are not signed. Needs the new service, and the new web kit on both sides.
- Changed: the signals of a pair room go straight to the other person's place, and no other copy of the service is asked where they are.
