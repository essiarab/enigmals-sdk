# Changelog

## 0.18.0 - 2026-12-08

- Added, the host kit: what every host's server still wrote beside the service, once, for any host
  (docs/design/host-completeness.md K0a; no service behaviour changes, the host interfaces stay
  2.3 and 2.2). `calls/devices`: `normalizeCallKey`, `deviceTag`, `PROTOCOL` and `MIN_PROTOCOL`,
  the call checklist (`REQUIRED`, `CHECK_ITEMS`, `checklistOf`, the web kit's names, both pinned by
  `contracts/fixtures/v2/kits/checklist.json`) and `blocked`,
  `capable`, `outdated` of a phone's row; the service's own call key form, device tag and protocol
  numbers now come from it, so a host's copy cannot drift. `events`: `createHostEvents` (`on`,
  `take`, `handlersOf`: each event checked against its area's contract, taken once by its id in the
  host's store or this process's memory, a handler that throws logged and the next run, `skip`).
  `readers`: `startReader` (an area's reader on its own connection, its minute's tick, stopped
  once; `null` where it did not start) and `consumerName`. `testing`, never loaded by the service:
  `startFakeService` (the calls', messaging's and the key directory's host APIs over HTTP on
  127.0.0.1, every request and answer held to the contracts, with conversations, read positions,
  unread counts and system lines kept as the service keeps them; every API case of the fixtures is
  asked of it in the repository's tests) and `fakeStream` (the events' streams in memory, written by
  the service's own writers, read by the kit's readers).
- Fixed, a reply to a text of many emoji was refused: its snippet, cut by characters, went past the
  200 UTF-16 units every device checks when it seals and opens an entry. A send now cuts
  `replyTo.snippet` itself to the longest beginning of whole characters within 200 units (a quote of
  150 emoji keeps 100); the web kit gains `snippetOf(text)`. The limit stays in units, so every
  device of today takes every new reply.
- Changed, a pair room's `enter` made while there is no connection waits for it (`entering`, the
  connection held as in a call meanwhile) and asks when it comes; only `leave` or `close` give it up.
  It was asked at once and given up after 15 s.
- Added, `useTyping(conv, { stopAfterMs })`: this person's typing is told off by itself
  `TYPING_STOP_MS` (1,500 ms) after the last key, and when the conversation changes or the component
  goes while it is on (`stopAfterMs: 0` for none, as before).
- Changed, `useGifs(query, { debounceMs })` asks once the query stayed the same for
  `GIFS_DEBOUNCE_MS` (400 ms; `debounceMs: 0` asks at once, as before).
- Added, `useConnection(socket?, { optimistic })`: a socket of the page's own followed (a guest's),
  and "connected until said otherwise" while the first connection opens.
- Added, `useLinkQa(code, { enabled })`: a link meeting's Q&A from React (`questions`, `ready`,
  `error`, `ask`, `vote`, `answered`, `remove`).
- Added, the limits a page writes against: `ROOM_LIMITS` (a room's chat line 1,000, question 500)
  and the call engine's `MEETING_CHAT_MAX` (1,000), pinned to the service's by
  `contracts/fixtures/v2/kits/limits.json`.
- Added, to the call engine's entry, the remote pointer's geometry: `containFit`, `contentBox`,
  `toShared` and `isUnit`.
- Added, the call's moves: `CALL_MOVES` and `canMove(from, to)` in the call engine's entry, the
  table in `docs/design/call-protocol.md` 6 and `contracts/fixtures/v2/kits/call-moves.json`; the
  engine's tests fail on any other move. Fixed with it, an answered ring moves straight from
  `incomingRinging` to `connecting`: a listener saw `idle` between the two.
- Added, presence's idle rule in the kit (`ClientConfig.presence.idleAfterMs`, `createPresence(socket,
  { idleAfterMs })`, `PRESENCE_IDLE_MS` 5 minutes): idle once that long passed without a pointer, a
  key, a touch, a wheel or a scroll while the page was shown, or hidden; active again at the first.
  The page port gains `onActivity` (`browserPage()`'s told at most once a second,
  `ACTIVITY_EVERY_MS`). Unset, idle stays the host's to say (`presence.idle(on)`), as before.
  `statusNow(status, now)`: a Busy whose end passed reads Online.
- Changed, `usePresence` draws a Busy again as Online at its end (one timer, the nearest end), and
  answers no status (null) for anyone while the person's own standing is `hidden`. It answered the
  statuses as told until the service told them again.
- Added, the reach sensor owned by the client: `ClientConfig.reach` (`{}`, or `{ storage, prefix }`)
  loads the sensor (`calls/reach`) at the first connection, starts it on the client's socket with the
  service's relay servers (`GET /api/calls/ice-servers` through `client.request`), tells it at each
  connection and stops it at `close()`; `client.reach` (`sensor()`, `snapshot()`, `subscribe()`)
  and `useReach()`. Absent or `false`, nothing is loaded (a host that starts its own, as before).
- Added, `client.links` and `client.rooms` keep their lists in the client (`state()`, `subscribe`,
  `hold`, `refresh`): read when the first page shows them, shared by every page that does, one read
  at a time (asked meanwhile: once more after it). A link made or taken back is in the list at once;
  a room made, changed (`update`, `remove`, `cancel`, `end` of `client.rooms.room(code)`), or named
  by the service's events to the person (`meeting-ended`, `-admitted`, `-denied`, `-role`,
  `-lobbied`, `-removed`) is read again where a page shows it. `client.rooms.view(code)`,
  `invitations(code)` and `transcript(code)` are the same for a room (null for a 404; the
  transcript read again while its recap is written or queued, only while shown; a route that
  invites, or sets the transcript, reads them again), with the hooks `useRoomInfo(code)`,
  `useInvitations(code)` and `useTranscript(code)`.
- Changed, `useLinks` and `useRooms` read the client's lists: two components make one request and
  both see a link one of them made; a component mounted while another shows the list does not read
  it again (each mount read it). Both answer `loading` too.
- Added, the call lock's feed: `shell.followLock(socket)` asks the person's call at once, at each
  connection and when the page is shown again, and `shell.lockTakers.add(takeLock)` hands every
  answer to an ask (`askLock`'s too) to the page's call engines; `useLockFeed(shell, socket?)`,
  `useLockTaken(shell, engine)`, and `useCallButtons(shell, socket?)`: per person `{ mode: 'call' |
  'return' | 'busy', elsewhere }`, codes only.
- Changed, the call checklist is asked again when the page is shown and on `phone:checks`
  (`shell.checklist.watch(socket)`, which `useChecklist(shell, { socket })` uses);
  `checklist.refresh()` in an Android app (`mayTakeCalls`) asks the host's server again through
  `recheck` (it answered null outside the iPhone app); `ShellConfig.registered` says whether the
  iPhone rings for the person (`Checks.registered`; without it, `capable` as before).
- Added, `useFiles(lines, { contact, urls: true })`: each opened file of these records gets its
  object URL (`url`), made once for its bytes, revoked when its record goes, when it is opened again,
  and when the component goes.
- Added, a merged view's receipts: `View.readBy` (per conversation, the furthest position anyone
  else read) and `readUpTo(conversations, me)`.
- Added, reactions on screen for any page: `useBursts({ kinds, ms, max })` in `calls/react`
  (`{ bursts, add }`), the list `useCall` already showed, and `useLiveRoom`/`useRoom` answer a room's
  `reactions` from its `reaction` events (`options.reactions`: `kinds`, `ms`, `max`). One list for
  both, the rooms' kit's `createBursts`. Changed with it: `useLiveRoom` answers a new object
  (`{ ...state, reactions }`) where it answered the live room's state itself.
- Added, who speaks: `useSpeaking(level, { at, holdMs })` and `useActiveSpeaker(levels, { everyMs,
  at })` in `calls/media/react`, `loudestOf` with `SPEAKING_LEVEL`, `SPEAKING_HOLD_MS`,
  `ACTIVE_SPEAKER_LEVEL` and `ACTIVE_SPEAKER_EVERY_MS` in `calls/media`. `useRoomMedia` gains
  `activity` (the person's own voice, as sent or by the page's `ownLevel`, and a shared screen told
  to the room as its activity), `me` and `levels()` (every voice, the person's own included).
- Added, which tracks a room's page asks for: `wantedFor({ people, me, shown, pinned, sharing,
  capped, max, layer })` and `ROOM_VIDEOS` (root entry and `calls/rooms`), the service's camera limits
  pinned by `contracts/fixtures/v2/kits/limits.json`.
- Added, sharing a screen: `canShareScreen()` and `openScreen()` in `calls/media` (and the rooms'
  kit), and `useRoomMedia`'s `share()`, `stopShare()` and `sharing`.
- Added, full screen, a small picture's corner and a picture's shape in `calls/media`:
  `takeFullScreen`, `fillPage`, `leavePage`, `pageFull`, `canFillPage`, `playerRoute`, `inPlayer`;
  `cornerAt`, `cornerFor`, `readCorner`, `keepCorner`, `CORNERS`; `shapeOf`, `ratioOf`; and the hooks
  `useFullScreen(ref, active, { onNote })` (Safari's own player on an iPhone), `useSnapCorner({ key,
  storage, within, onTap, onMoved })` and `useVideoShape(ref, active)` in `calls/media/react`.
- Added, voice notes: `createVoiceRecorder({ maxMs, name, onRecorded })`, `recordedType` and the
  React entry's `useVoiceRecorder()` (`{ state, seconds, problem, start, stop, cancel }`; failures as
  codes: `blocked`, `unsupported`, `failed`).
