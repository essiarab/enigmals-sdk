# Changelog

## 0.19.0 - 2026-12-08

- Added, the unread reminder (docs/design/host-completeness.md K3a, S7; messaging's host interface
  2.3, additive): for a tenant whose record sets `messaging.unreadAfterS` (300 to 86,400 s;
  `CALLS_TENANT_<ID>_MSG_UNREAD_AFTER_S`; `registry messaging <id> unread <seconds>|off`), a member
  who has not read a conversation that long after the first message they had not read is told to
  the host once, `conversation.unread { conv, key, kind, context, user, from, since, unread }`, so a
  host only sends its reminder (its mail) and drops its own tracking of `message.posted` and
  `conversation.read`. One sorted set a tenant (a later message does not move a member's entry, a
  read removes it), one timer a copy every 60 s (each entry removed before it is told: two copies
  tell it once; at most 100 a tick), and only where the member is still in the open conversation
  with something unread. From positions and metadata only. Off: no key, no timer.
- Added, the person's presence choice kept by the service (K3a, S9; the calls' host interface 2.4,
  additive; call protocol 2 gains `presence:choose`): for a tenant whose record says
  `presence.choice: 'service'` (`CALLS_TENANT_<ID>_PRESENCE_CHOICE`; `registry presence <id> choice
  service|host`), a page chooses Available, Busy until an instant or with no end, or Hidden
  (`presence:choose { mode, until? }`, acknowledged `{ ok, own }` or a code: `not_enabled`,
  `rate_limited`, `invalid`, `unavailable`), kept in `presenceChoices` (a row only for a choice that
  is not Available; a Busy with an end gone at its end), read once at a person's first page beside
  the `presence` callback, told to each page as it connects and to all their pages when it changes
  (`presence:own`). The `presence` answer's `mode` and `until` become optional: left out, the stored
  choice stands; said, the host's word wins. `presence/set` is kept as the person's choice (the
  hand-over). `users/export` answers `presence` and `users/delete` removes it
  (`deleted.presence`). The web kit: `client.presence.choose(mode, until)` and `usePresence`'s
  `choose`. The host kit's stand-in: `unread(key, user)` and `presence: 'service'` (`choices`). A
  tenant whose host keeps the choice is served as before.
- Added, the calls' record (docs/design/host-completeness.md K2a); the calls' host interface is
  **2.4**, all optional. The host API's `calls/recent` (`GET calls/recent?user&limit&before&with`):
  a person's recent calls, newest first, read from the service's own record of them by its indexes,
  nothing written. `authorize`'s `to[].conversation`: where the tenant has messaging, a missed call's
  line (`{ type: 'missed-call', data: { from, callId } }`) is written by the service itself, once by
  the call's id, after `converse` for a key messaging holds no open record of, and told in
  `call.missed`'s new `line`. `authorize`'s `policy.meetingPush`: the service sends a person rung to
  a small meeting who is away the ring's notification ("Incoming group video call" in their
  language), replaced once their ring is over. The tenant's call settings in its registry record
  (`calls`: native calls' mode and testers, the video codec, the kept lines' numbers): with the
  registry as the tenants' source `PUT settings` writes the record (audited, its actor `via:
  'host'`; nothing written when it says the same) and every copy follows it; `GET settings` (the
  call `settings/read`) reads them with where they are kept; `PUT settings` gains `testers` and
  `lines`; the console's Settings page gains a Calls card. A record of before 2.4 is served the
  state its host last told until the host's next `PUT settings`. The host kit's `startFakeService`
  answers the new calls (the settings kept as told, no recent calls).
- Added, a two-person call's kept lines (docs/design/host-completeness.md K2b, S3; the calls' host
  interface 2.4, additive). Where a host's `authorize` answer says `policy.keepLines`, the service
  keeps the call's caption lines itself: from the answer to the end, each line once as its
  speaker's own socket sent it, the first 2,000 of at most 500 UTF-16 units, sealed at rest
  (AES-256-GCM under the tenant's lines key, derived from `CALLS_SEAL_KEY` or the tenant's own with
  its id) in the state store while they wait and in `callLines` (chunks of 100, written at most once
  every 5 s a call and at its end, no timer), deleted the tenant's `calls.lines.keepHours` after the
  end (24 when unsaid) by a TTL index; a caller starts at most `calls.lines.perHour` kept calls an
  hour (20; past it the call connects and keeps nothing). The host API's `calls/transcript`
  (`GET calls/transcript?callId&after`: 500 lines a page, while the call runs too; 404 without kept
  lines) and `calls/transcript/remove`; `call.ended`'s and `calls/recent`'s `lines` (how many are
  kept); `users/export`'s `lines` (the lines the person said) and `users/delete`'s `deleted.lines`
  (both people's lines of every call they were in). The only place the service stores what was said
  in a call, stated on the security pages. `deploy/enigmals-deploy.sh` makes `CALLS_SEAL_KEY` once
  where `settings.env` has none. The host kit's `startFakeService` keeps lines handed to it
  (`keepLines`), reads and removes them, and tells their call's end (`endCall`).

- Added, group conversations the service keeps (docs/design/host-completeness.md K3b, S8;
  messaging's host interface 2.4, additive; messaging protocol 2 gains `grp:*`): for a tenant whose
  record turns them on (`messaging.groups { max, perDay, askedPerDay, keyPrefix }`, 4, 10, 30 and
  `group:` by default; `CALLS_TENANT_<ID>_MSG_GROUPS`; `registry messaging <id> groups on
  [max=<n>] [per-day=<n>] [asked-per-day=<n>] [prefix=<word:>] | off`, also through the deploy
  script), a person's page makes a group of the people it asks (`grp:create`), the creator asks more
  (`grp:invite`) and removes someone (`grp:remove`), an asked person accepts or declines
  (`grp:answer`), anyone leaves (`grp:leave`), and `grp:list`/`grp:get` read them; `grp:changed`
  tells the people concerned. The service's rules: a person joins only by accepting and reads from
  then on; an asked person sees the name and the people and nothing said; the creator's place
  passes to whoever joined first; at most `max` people asked and in; the day's budgets, refused
  attempts counted; `not_found` for whatever a person may not see. The host's: who may bring whom in,
  the new optional callback `group { from, action: create|invite|accept, add, alongside, group? }`
  answered `{ allow }`. The service states the group's conversation (`<keyPrefix><id>`) itself,
  answers `converse` for it, and rings a group's call without asking the calls' `members`. Host API:
  `PUT groups` (a host's hand-over under its ids: the conversations and their encryption do not
  move; an older `rosterRev` ignored) and `groups/remove`; the event `group.changed`;
  `users/export`'s `groups`, `users/delete`'s `deleted.groups`. One collection (`msggroups`, one
  index), no timer. **A group's name and member list are kept in clear as metadata** (the owner's
  decision of 8 December 2026: an asked person must see the name before joining), as a room's title;
  its messages stay end to end encrypted. The web kit: `client.groups` (kept in the client, shared)
  and `useGroups()`, `useGroup(id)`. The host kit's stand-in keeps the groups handed to it
  (`groups`). A tenant without the setting is served as before.
