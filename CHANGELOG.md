# Changelog

## 0.26.0 - 2026-12-23

The service and the web kits (the client, the engine). The Android and iPhone kits have no change of their own.
Nothing changes for a tenant that does not turn it on. The service first, then the kits: a page of 0.26 against an
older service shares nothing (`refused`).

- Added: where people are (`docs/design/location.md`). A person shares their place with the people of a conversation
  once, live for a time they chose, or with no end; the others see the latest one, its age and its end. A place is
  sealed on the sharer's device and signed by it: the service cannot read it, and neither the service nor somebody
  else in the conversation can make one up. The latest alone is kept until the share ends, in memory only.
- The host decides who may and how, a member at a time: `locate` in a roster's row (messaging host interface 2.9), a
  list of `standing`, `live` and `once`; for every member of the groups the service keeps, `locate` in the tenant's
  `_MSG_GROUPS`. A share of any other way is refused. A share ends by the
  service's clock, and at once as its person stops it, loses the right, leaves or is removed, or the conversation
  closes. The host reads who shares and until when, never where, and can end it (`locations`, `locations/stop`).
- **The deployment gains a container**, `redis-places` (`deploy/compose.yaml`, 64 MB): the places' own Redis, with no
  append-only file, no snapshot, no volume and no swap. Nothing to set in `deploy/settings.env`; send the whole
  `deploy/` folder, then `up` or `swap` start it before the copies. A copy without it serves everything else and
  answers `unavailable` to a place; one that hangs holds up a roster's statement, a removal or a deletion for two
  seconds at most. A tenant has 10,000 shares at most, half of what the store holds. An embedded library gives `platform.redis.places` itself, or has no locations.
- The web client: `ClientConfig.location`, `client.location`, `useLocation`, `usePlaces`. It keeps a share's place new
  while the page is open: every 5 minutes, after 100 metres, and when somebody asks; never while it is hidden.
- Fixed, the engine: a device that joined a chat's group again by itself, or was let in again, kept what had been taken
  down meanwhile (a moderator's removal above all; an author's own delete arrived another way) and would still have
  given its key. It reads what changed since the last it knew, and erases it, before it says that it is up to date.
- The stand-in of the service for a host's tests answers `locations` and `locations/stop`, and `locate(key, user,
  { how, until })` begins a share.
- Messaging protocol 2 gains `loc:share`, `loc:put`, `loc:stop`, `loc:get`, `loc:mine`, `loc:at`, `loc:gone` and
  `loc:wanted`, all optional.
