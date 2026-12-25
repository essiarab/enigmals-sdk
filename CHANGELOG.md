# Changelog

## 0.29.0 - 2026-12-25

The service, the host kit and the web kits (the client, the screens). Messaging's host interface 2.11; the calls' and both phone kits
as they were. Nothing to set, no new collection; one new index on `msggroups`, made at the start. The service first: every older kit and
host goes on as before with it. **Before going back past this version, a host takes the children out of its groups**: an older service
does not know who comes with them (`docs/design/groups-with-companions.md` 8).

- Added: people who come with a member of a group the service keeps, as a child's parents do. The host says who in its answer to
  `group` and in `groups` (`companions`), and the service brings exactly those: in as the member comes in, out as the last member
  they came with goes, reading from when they came. They count in the tenant's `max`, read and write, and change nothing of the group. A page
  can name nobody. `group`'s request says `companions` from now on; a host that brings any refuses a request without it.
- Added: `groups` says why it ignored a group (`why`: `same`, `older`, `busy`, `too_large`, `admins`), so a host's outbox knows a repeat
  that was done from a group it has to read again. The pages of a group handed back are told.
- Added: a group's page shows whom somebody came with, under the app's own sections, and says who goes with a member before
  they leave or are removed. The web client: `with`, `companionIn`, `powersOf(...).leave`, `calls`.
- A group that holds a companion has no calls: the service rings nobody from it, and its chat has no call buttons.
- Fixed: a group whose conversation was not stated after a change (the store away at that moment) kept somebody taken out of it
  in its conversation until the group's next change. It is stated again as the host repeats its call, and as a member's page reads the group.
- Fixed: a tenant's ceiling set below a group's size kept the group from being made smaller in its conversation, and `groups`
  from taking somebody out of it.
- Fixed: a group past a tenant's ceiling set lower since could write nothing any more a week after its last change (`too_large`).
- Fixed: the host kit's stand-in service counted only those in as holding a place in a group; those asked hold one too.
