# Changelog

## 0.20.1 - 2026-12-08

- Fixed, a page's ask of its person's call was never answered (found by the first tenant's nightly
  check, 8 December 2026). The web kit's shell asked `call-state` with `{}` (`askLock`, on every
  connection, when the page is shown again, and as a page opened from a ring's notification asks),
  and the service, whose schema took no payload at all, dropped the ask as invalid. The service now
  takes the ask with nothing or with an empty object (anything in it is still no ask), so the web kit
  of 0.20.0 and the phones' kits, which send `{}` too, are answered; the web kit asks with no payload,
  which a service of 0.20.0 answers. Call protocol 2 is unchanged (`call-state` carries nothing; an
  empty object is the same ask); the scenario `call-state-ask` plays both against the service.
- Fixed, a conversation a page opened before the client's first connection was refused and never
  asked for again. Until it first connects the client has no socket and answers every ask
  `unavailable`; the messaging state took that for the service's refusal ("could not be opened"
  until the person pressed Try again). An open that had no connection to go on (before the first
  one, or while one is lost) now says no refusal and is asked again as the connection comes (on its
  `connect`, nothing polled), so `useConversation`, `client.thread` and `unopenedThread` open by
  themselves and a host needs no hook of its own for it. A refusal the service gives is said as
  before.
- Removed, the HD rooms' unused AI settings `stt` and `translate` (the owner's decision of 8
  December 2026; docs/design/room-host-interface.md 6). Designed for rooms and never built, they
  were kept with a tenant and read by nothing: `recap` (`off` or `host`) is the rooms' one AI
  setting. `CALLS_TENANT_<ID>_AI` and the registry's `ai` are `{ recap }`; a setting or a registry
  document of before that still names `stt` or `translate` is taken (with the values it took
  before) and they are dropped, a document at its next change. The console's Settings and the
  operator's page lose the speech and translation fields (`ai.stt`, `ai.translate` and
  `ai.stt=service` leave the role matrix; a PATCH naming them is refused `invalid`). The calls'
  host interface stays 2.5: the `room` answer's `policy.ai.stt`, which 2.0 to 2.5 asked for, is
  now optional, taken and ignored (a host may leave it out where the service is this release or
  later). A two-person call's server captions and translation (`policy.serverCaptions`,
  `policy.translate`, the `translate` callback) are unchanged.
