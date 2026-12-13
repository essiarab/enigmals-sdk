# Changelog

## 0.21.1 - 2026-12-13

- 0.21.0 was never published: its release run lost the network part-way through on GitHub's side (13 December 2026) and left a partial Android kit in GitHub Packages, which refuses the same version again. 0.21.1 is the same code.

- Added, a picture that never shows its first frame is rescued (the owner's decision of 10 December
  2026; docs/design/first-frame-rescue.md, found by the first tenant's nightly check of that day: a
  meeting tile stayed blank for the whole call, because the video watchdog judged a picture only
  after its first frame). Once the other side said its camera is on itself (a two-person call's
  `call-media` in this call, a meeting person's `media` signal on that link; never the default
  before it, a camera off, a shared screen, an app in the background, a call on hold or voice only)
  and the connection is up and the page shown, a picture without a first frame after 8 s (12 s on a
  relayed connection; 3 s more on the side that did not place the connection) starts an episode,
  `nostart`, with the freeze's steps in their order: a key frame, a lower picture only where packets
  are lost, the other codec, an ICE restart, a new connection (once a picture). A second round 60 s
  later takes what may be taken again; then it is given up (`gaveup`, about 1 min 45 s in) and the
  picture is `unseen` until a frame comes or the camera is said off: the call snapshot's `unseen`,
  `useCall`'s `isVideoUnseen` and `unseenPeers`, for the host's quiet "No video". Three episodes a
  picture at most. A report without any video counts as nothing arrived (it was a held reading).
  The person who sends is told nothing new; the phone kits are unchanged.
- Added, the two sides never take the same step that negotiates at once: a codec switch, an ICE
  restart or a new connection is not done on a call or a meeting link where either side did the
  same within that step's wait (two new connections that cross replace each other's, and the call
  ended 10 s later; a test proves it). The call's watchdogs are kept while their picture is away
  from the list (a meeting link being offered again), so their limits outlive the connection.
- Added, an HD room's camera whose packets arrive and that shows no frame is waited for the same
  way (in an encrypted room only once the media worker opened a frame of it: the media keys'
  `opened(key)`), asked for again twice at most, the room's connection replaced for it once and only
  while no received camera plays, then said unseen (`onUnseen`, `useRoomMedia`'s `unseen`). A camera
  of which nothing arrives is not waited for: a room has no word for "camera on" yet.
- Added, the service counts it (call protocol 2, additive): `call-video-recovery` takes the events
  `nostart`, `gaveup` and `started` (once a picture, with how long its first frame was waited for and
  its `path`), and `episode: 'start'` on the episode's events; `call_video_recovery_total` gains the
  label `episode` (`freeze`, `start`), and two histograms: `call_video_start_seconds` (a never-started
  picture's rescue, by step) and `call_video_first_frame_seconds` (every awaited picture's wait for
  its first frame, by path), from which the 8 s and 12 s are corrected after a week. No person, call
  id, address or device in them. A service older than the kit drops the new events.
