# Changelog

## 0.33.0 - 2026-12-28

The service and the web kits. Nothing to set, no new collection and no index; the way back to 0.32.0 is a plain `rollback`. The service goes first: with an older one the new kit works as before.
Every kit of before goes on with the new service.

- Fixed: a call declined on one device rang on in the person's other browsers, and in their phone's app, for the rest of the minute, and an Answer there opened a call with nobody on it. Every
  way a ring ends unanswered (declined, also from a notification; an answer that failed; a call link's guest declined; a pair the host parts) now ends it on every device at once, and an answer to a call that is gone is told so. It is the service's
  fix: pages and phone apps of before gain it without an update. The new web kit also ends a ring that was over while its page had no connection.
- Fixed: a call that rang as the host parted the two (`pairs/revoke`, `users/shut`, a tenant suspended) rang on in a phone's notification and in the web push.
- Fixed: after the service's database was put back from a copy, part of a person's backup was no longer saved. Each device now compares itself with the backup once more and puts again what the copy lacks.
- Security: a service that said "not found" could take a device back to an older state of its backup. A device never goes back now: it writes past the highest number it ever saw (`docs/design/backup-numbers.md`).
- Added: `again` in the backup's state: the ways to open the backup that a restore of the service took back. The person makes a new recovery code, or adds a passkey again.
- Fixed: a call whose other side could not be checked within 3 seconds stayed `unchecked` to its end. A late answer counts now, and the check is asked for once more: `security` can become `verified` during a call, and a connection that turns out not to be theirs is ended then.
- Not in it: the iPhone kit's own access to the notes still refuses a list older than it saw, until the list has moved past it. After a restore, a transcript or summary that only an iPhone or an older web kit holds can then be removed there (`docs/design/backup-numbers.md`).
