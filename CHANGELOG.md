# Changelog

## 0.22.2 - 2026-12-14

- 0.22.1 also stopped at the packages' check (one more name in this list read as a domain), again after the Android kit was uploaded to Maven. 0.22.2 is the same code, the whole list checked with the release's own scan first.

- 0.22.0 was never published to npm: its release run stopped at the packages' check (this list named the engine's AI entry in a way the check reads as a domain), after the Android kit was already uploaded to Maven as 0.22.0. 0.22.1 is the same code.

- Added, AI on the device for the web (docs/design/on-device-ai.md 23; phases A0 to A2, the owner's
  answers of 13 December 2026): a new entry `@essiarab/enigmals-web/ai` (`createAi`), with
  `ai/react` (`useAiCapability`, `useCallAi`) and `ai/worker` (`serveAiWorker`). Captions are
  recognised in the page by open models the kit ships (Whisper small, 252 MB, and large-v3-turbo,
  566 MB, both MIT; Silero's voice detector, 2.2 MB), run in a worker the host makes with the
  inference runtime it installs (Transformers.js): the web kit keeps no npm dependency. Model files
  are fetched once by GET from the models' address the host names (no default; EnigmaLS's one bucket
  for all tenants), at `<url>/<sha256>`, each 8 MiB part checked against the kit's manifest as it
  arrives, kept in the Cache API under `<tenant>-ai-models`, handed to the worker as bytes (the
  runtime loads nothing remote and its fetch refuses). A capability is `ready`, `downloadable`,
  `downloading` or `off` with a reason code; `ai.prepare` (from a tap) downloads, loads and runs the
  speed test (a 5 s sample in at most 2.5 s, kept per model; a desktop too slow for the turbo tier is
  offered the small one); nothing is downloaded on a data-saving connection. A language is offered
  only where its model passed the owner's bar (word error rate at most 25 % on our recordings and a
  FLEURS sample): small for English, German, French, Dutch and Arabic; turbo (desktops with WebGPU
  and half floats) for all six. No built-in browser or phone model is used.
- Added, a call's captions, consent and transcript on the device (`ai.captions(the engine's ai)`): the
  reader's device recognises each voice it plays; where it cannot, the speaker's device sends its
  own lines on the call's new data channel `<tenant>-data` (negotiated, id 8; a two-person call's
  connection and each link of a small meeting; `{ t: 'ai', v: 1, lang, own, need }` and
  `{ t: 'caption', id, text, final, lang }`, contracts/fixtures/v2/ai/data-channel.json). A person may
  refuse live captions of their own speech (`refuse`, `call-ai-consent { feature: 'captions' }`). A
  transcript is kept on the device through `client.notes` (`keep`): every other person is asked in
  every call (`call-ai`), no answer is no, a line of another person is written only while their yes
  stands (`allow`, `call-ai-consent { feature: 'transcript' }`), the consent record is the note's
  `meta`; a transcript exports as text or JSON marked as machine-made (`ai.export`). The engine gives
  the call to the AI entry as the engine's `ai` (its people and voices, the data channel, the switches),
  and exports `dataLabel`, `readData`, `writeData`.
- Changed, the web kit sends no caption line through the service and no audio anywhere: the browser's
  `SpeechRecognition` (which in Chrome sends the microphone to Google) and the service's speech route
  are no longer used. `engine.say(text, lang?)` sends on the data channel (a peer without one is told
  `caption-status: unsupported`); `setTranslation` no longer tells the service; the server's
  translated lines are not taken. `useLiveTranscript` takes `ai` and `engine` (and no longer
  `speech` or `transcribing`); without `ai` it recognises nothing. An encrypted room's lines are sent
  sealed only (never their text beside them); a room in clear gets no captions. Removed:
  `SpeechPort`, `captureSpeech`, `toPcm16`, `loudness`, `SPEECH_PIECE_MS`, `SPEECH_FAILURES`,
  `TARGET_RATE`, `SILENCE_RMS`, `AUDIO_CAPTURE_TRIES`, `RESTART_MIN_MS`, `RESTART_MAX_MS` of
  `calls/react`. Call protocol 2's `captions` case stays the contract of older builds and of the
  service's relay; the web kit no longer plays it.
- Added, the service relays `call-ai` and `call-ai-consent` (to the other person of a running
  two-person call, `to` deciding when a payload names both, or to a small meeting's room) within the
  signal budget, and records them on the call as one `CallEvent` of type `ai` (64 entries, each
  person's first kept and then the latest: who, which, on/off/allowed/denied, when; whoever switched
  always among its people; in the person's export; no host event); `ai-usage`, on a budget of its own
  (`ai`), is counted (`ai_capability_total`, `ai_use_total`, `ai_use_reason_total`,
  `ai_use_lang_total`, `ai_prepare_seconds`, `ai_caption_lag_seconds`, `ai_summary_seconds`) and kept
  nowhere; `call_ai_total` and `captions_relayed_total` (lines still through the old relay).
  Fixtures: contracts/fixtures/v2/ai/; `<tenant>-data` in tenant-names.
- Fixed before release, the review of 13 December 2026 (docs/design/on-device-ai.md 23.5): a call's
  AI follows the port's call (answers, refusals, the transcript and its lines are one call's; the
  next call asks again), one AI a port shared by its holders; the hello also says the sender's
  refusal and transcript answer (`refused`, `allow`; the stricter of the two ways holds); a line of
  another person is kept only when its speech began while their yes stood (the worker says when it
  began); each session has its own memory in the voice detector and a model runs one input at a
  time; in a page the runtime's WebAssembly must come from the worker's own origin (`wasmPaths`) and
  the worker's network is locked (`lock.ts`); refusing one's own captions no longer stops one's
  captions of others; `useLiveTranscript`'s `refuse` holds in rooms, and it gives `keep`, `allow`,
  `asked`; a peer's data channel has a budget; partial lines are cleaned and lines lose bidirectional
  overrides; a transcript stops at 5,000 lines and says a store's refusal; consent changes are lines
  of the transcript as they happen; an older build's relayed lines are the AI entry's under the same
  rules; `engine.say` sends nothing while this side refuses; a note of an undone keep is ended; a kept
  model file is hashed again as it loads. The isolation check reads more ways out. And after its
  re-check (23.6): a two-person call that becomes a meeting is the same call (the engine's `call()`
  gives its `root`); consent is recorded only when it changes what holds, at most 20 consent lines a
  person; consent lines (`zxx`, `CONSENT_LANG`) are never in the search, left out of
  `client.notes.read` unless asked for (`consent: true`) and marked in the text export, and a spoken
  line never looks like one; one AI a port merges its holders' options (`conv`, `speaks`); the lock
  takes exact files or folders, no query, no redirect, and refuses `WebSocketStream`; a peer's budget
  is checked first; the service finds a person's switches by `ai.by` too; a recogniser's line
  without `spokenAt` is never kept.
- Added, the AI isolation check (`scripts/checks/ai-isolation.mjs`, in CI and the pre-push hook):
  web/ai/src imports nothing from outside itself but React, names no network function but in the
  models' store, and ships no model under a licence outside the owner's list. The plaintext harness
  gains `wrapClientSocket` and AI canaries (tests/unit/ai-plaintext.test.js). A CPU bench outside
  the kit (web/ai/bench).

- Added, on-device AI's search index and notes store (docs/design/on-device-ai.md 8, 9 and 22; phase
  A3). The encryption engine's database is version 2 with two new stores: `aiIndex`, a search index
  of every message this device opened (character trigrams of the folded text under a blinded key
  made on the device, sealed lists of places), kept in the same transaction as each message's
  changes; a deletion's or redaction's words leave the index before the write answers; and
  `aiNotes`, the transcripts and summaries the AI entry keeps. `client.search.all(query, { before,
  limit, kinds })` searches every conversation and the kept notes on the device, newest first, a page
  at a time; `client.search.fill(conv, { pages })` indexes older pages. `client.notes` (`start`,
  `append`, `end`, `summary`, `list`, `read`, `keep`, `remove`, `limit`, `sync`, and the `notes`
  event) keeps transcripts and summaries: 30 days unless kept, never past their conversation's
  disappearing time, removed with their terms at their end. With the backup on they are sealed into
  the person's vault (`ai/list`, `ai/<id>/…`, under the backup key: the key directory sees blobs it
  cannot open, padded to steps of 4 KiB), so their other devices have them; removals and ends reach
  every device; at most 300 notes and 16 MB of the vault. A message of more than 1,000 distinct
  trigrams, and a conversation past 100,000 terms of its own, are searched by a scan instead (a
  hostile peer cannot make the index grow without bound).
- Added, AI on the phone for the Android kit (docs/design/on-device-ai.md, phase A7, with the owner's
  answers of 13 December 2026): the optional module `com.essiarab.enigmals:enigmals-ai`. Captions of
  the app's own two-person calls (Whisper small, 8-bit, with Silero's voice detector on ONNX Runtime),
  their translation, transcripts kept on the phone with everyone's consent, summaries, "Ask this
  conversation" and "Draft a reply" (Qwen3 1.7B, 4-bit, on LiteRT-LM), all on the phone, only with
  the open models the kit names (MIT, Apache-2.0, BSD, MPL-2.0 or CC-BY-4.0), downloaded once from
  the address the app configures and checked against their SHA-256. A capability is offered only for
  a language the model passed the owner's bar for on the kit's own test set (captions at most 25 %
  word error rate, summaries at least 80 % of the facts and nothing forbidden) and only where the
  phone runs it fast enough; otherwise it is off with a reason, never sent to a server. Which languages
  are on is in the manifest, by this kit's own measures (below).
- Added, the Android engine's part (`CallAi`, `EnigmalsConfig's `ai``): the call's data channel
  `<tenant>-data` (id 8) with `ai` and `caption`, `call-ai` and `call-ai-consent`; the reader's phone
  captions what it hears first, the speaker's phone sends its own lines as the fallback; a person can
  refuse captions of their voice; a transcript holds a person's words only after their yes in that
  call (no answer is no). A kit with the module never uses the speech route or the service's
  translation. The default call screen shows the notices, the standing transcript mark, the question
  (inline, no time limit) and two sheet buttons, in six languages.
- Changed, the release's Maven check reads five Android artifacts (`enigmals-ai` added).
- Changed, the Android kit's AI follows the wire merged with the web kit (contracts/fixtures/v2/ai):
  the hello's `refused` and `allow` (a refusal counts from either channel; a yes needs the relayed
  yes standing when the speech began and no contradicting hello), the fixtures' limits, a budget on
  each peer's data channel (40, then 20 a second), the consent record and its consent lines (`zxx`)
  as the web writes them, `ai-usage` counts of captions, and a call grown into a meeting keeping its
  AI. Its models' manifest takes the shared shape, and its speech files are the web kit's very
  objects in the one bucket (`<models url>/<sha256>`). Measured on this kit's own path (our
  recordings and FLEURS, the worse counted), Whisper small captions en, de, fr, nl and ar (fi 27 %:
  off); the speed test is the web's (5 s of speech in under 2.5 s). The text model opens no language
  yet (its measures are in the manifest).
- Fixed, the review of the phone kits (Android): this phone's own voice is taken after WebRTC's echo
  canceller (the capture's post-processing), never the raw recording, so on speakerphone the other
  side's voice is not kept as this person's; muted, the own voice is never recognised, sent or kept;
  consent is judged on the call's thread when a line arrives and the transcript is written by one
  thread from values only, a failed save shown; an answer can be changed or taken back; an app
  without the AI module still lets its person refuse captions, answer the question and see the
  marks, and the keeper keeps "stop" in a meeting; lines are cleaned as the web cleans them and the
  text export cannot be forged by a line; `spokenAt` is the capture time; model files' parts are
  checked as they arrive and a file is hashed again before it is loaded; relayed lines of older
  builds pass the same consent; the data channel's budget is counted before posting.

- Added, the iPhone kit's AI on the device (phase A6 of docs/design/on-device-ai.md, 24; the owner's
  answers of 13 December 2026): the optional products `EnigmaLSAI`, `EnigmaLSAIWhisper` (whisper.cpp
  b5907, MIT), `EnigmaLSAILlama` (llama.cpp b13171, MIT) and `EnigmaLSAICapacitor`. Only kit-shipped
  open models (Whisper small and large-v3-turbo as whisper.cpp files, MIT; Qwen3 1.7B, Apache-2.0),
  fetched by GET at `<models url>/<sha256>` from the address the app configures and checked part by
  part, in the manifest shape of contracts/fixtures/v2/ai. A language is offered only by our own
  measurement (phones/ios/bench): captions in all six languages on both Whisper files; translation
  between English and French only; summaries, "Ask this conversation" and "Draft a reply" off until
  the golden set is run. The app's own calls speak the web's wire byte for byte (`<tenant>-data`,
  id 8: the hello with `need`, `refused`, `allow`; captions) and keep its rules: the reader's device
  first, a refusal from either way, a yes only with no hello against it, a peer's channel held to its
  budget, a line kept only when its speaker's yes stood when the speech began, consent lines (`zxx`),
  a call grown into a meeting keeps its AI; transcripts sealed under a Keychain key, 30 days unless
  kept, never past the conversation's disappearing time. The call screen's words in six languages.
  Without `EnigmaLSAI` the app's calls keep the old speech route until the service removes it (A9).
  The page in the app's web view never reaches the app's calls (its captions in sessions of its own,
  refused while a call is live), never starts a download (the phone asks, with the size), and never
  lists nor reads kept transcripts: the phone's own screen shows them and gives the page one only when
  the person taps Open (the owner's decision of 13 December). A person can take their answer back
  from More during the call; a conversation's disappearing time caps its transcripts
  (`AIConfiguration.disappearing`); `EnigmaLSAI` carries its privacy manifest.
- Added, the iPhone kit's transcripts and summaries on the person's other devices (the owner's answer
  9, "synced now"; docs/design/on-device-ai.md 24.5): a native vault client, as a page never reads the
  phone's transcripts (the owner's decision of 13 December). The new product `EnigmaLSAIVault` (with
  the core, `E2eeCore`) seals them into the person's vault in the web's names and formats (22.3:
  `ai/list` with its `gone`, `ai/<id>/<k>` chunks of 200 lines with the `meta` in chunk 0, `ai/<id>/b`,
  every blob `{ v, pad }` padded to 4 KiB, sizes in UTF-8 bytes) and the web's sync step by step
  (`NoteSync`: the later keep and the earliest end win, 30 days on every device, deletions and ends
  reach the vault and the other devices, a catalogue gone after it was seen is `rolled_back`, a note
  that fails waits, 300 notes and 16 MB, 40 blobs a sync, a put 2 s and up to 30 s after a change).
  The backup key is the page's own, read from the Keychain item the page's engine mirrors and opened
  by the core's `StoreKey`; another key (a reset of the person's keys) starts afresh. The directory is
  reached by `DirectorySocket` (the kit's Socket.IO client, the person's call token the app supplies
  as its page has it, `{ token, v: 2 }`, with `keysOnly: true` added; bound by the device key's hello;
  opened at the first ask, closed after 30 s idle). A note made on the iPhone is read on
  the web and one made on the web on the iPhone, checked by shared fixtures both ways
  (contracts/fixtures/v2/ai/notes-vault). `EnigmaLSAIKit.vault` is set by the app once the person is
  signed in; `listTranscripts()`, `syncTranscripts(_:)` and `onTranscriptsChanged` serve the phone's
  screen; `AIConfiguration.personName` names the people of a transcript made elsewhere.
  `URLSessionTransport` is public for the app's other sockets.
- Added, a socket for the key directory only (key directory protocol 2, additive; key-directory.md 4):
  `auth: { token, v: 2, keysOnly: true }`, credential kind `keys`, taken with no Origin or one the
  tenant lists. It is never a page of the person: no room, no presence, not among the person's
  sockets, no calls' or messaging's events (each answered `refused`); it sends `id:hello` first
  (anything else before it `unbound`) and then `vault:get`, `vault:put`, `vault:list`,
  `vault:delete` of the notes' names only (`ai/…`); it is closed after five minutes at most, a person
  holds at most four on a copy, counted apart, and it is in a room of its own that the host's
  `sessions/end` and `users/shut` close with the person's other sockets. The iPhone kit's vault
  client uses it (https only, http on localhost for development).
- Added, the web kit's `engine.notesSync`: off by default for a page given the app's keys plugin
  (`native`: inside the app shell), on elsewhere, the host's word winning; off, the page's notes never
  touch the person's vault (none put, none taken, `synced: 'off'`,
  a removal leaves no tombstone), so the owner's decision of 13 December (a page never reads the
  phone's transcripts but the one the person opens) holds inside the app too; the phone's kit syncs
  them natively (on-device-ai.md 24.5).
- Fixed before release, the security review of the vault's notes (on-device-ai.md 24.5): a catalogue
  head with a number out of bounds (`1e300`, NaN, negative, more than 5,000 lines) is left as it is on
  the iPhone instead of stopping the app; a head saying more chunks than there are is asked only up to
  the first missing one (the web's sync too); a catalogue id that is no file name is never taken on
  the iPhone; the iPhone's backup key leaves memory when the sync stops.
- Fixed, the review of the iPhone kit's AI (on-device-ai.md 24.4): the other device's budget on the
  call's data channel is counted on WebRTC's own thread, before the hop to the main queue
  (`DataBudget`), so a flood never queues work there; the core no longer counts it again
  (`PeerLink.countsDataBudget`).
- Added, summaries, "Ask this conversation", "Draft a reply" and translation on the device for the
  web (docs/design/on-device-ai.md 25; phases A4 and A5, the owner's answers 15 and 17): on open
  models the kit ships, in the same worker as captions. `ai.summaries.make({ note } | { chat }, {
  purpose, language })` summarizes a kept transcript (kept beside it through `client.notes`) or the
  messages a page opened (kept only with `keep`, each line with its `until`; the summary's `until` is
  the earliest of them), in pieces that fit the model's context; every point names the lines it rests
  on, and a point whose numbers are not in those lines is dropped; what judges, compares, scores or
  recommends a person or reads a mood or manners is withheld (a word list per language) and the rest
  kept; a summary in another language than asked is refused (`wrong-language`); a failed save is
  `ok: false`; the result is marked as made by a model. `ai.ask(question, { lines, language })`
  answers from the conversation with its lines, or says it does not, and says when the conversation
  was longer than it could read (`partial`); `ai.draft({ lines, me, language })` drafts a reply; a
  conversation too long for the model is retried with fewer lines. `ai.translate(text, { from, to })`
  (at most 4,000 characters, else `too_large`; the result carries `made`) and
  `ai.captions(…).translate(on)` (and `useLiveTranscript`'s `translate`, each spoken line's
  `translated`, marked `ai`) translate on the reader's device. New capabilities `summary`, `assist`
  (questions and drafts) and `translate` (`{ from, to }`), prepared from a tap; a `signal` stops a
  summary, question or draft under way; a load or speed test that crashes the page is remembered and
  the next tap takes the next model; a host may forbid the GPU per capability (`gpu`). Models:
  Qwen3-4B-Instruct-2507 (2.9 GB) and Qwen3-1.7B (1.4 GB), both Apache-2.0, 4-bit, for desktops whose
  WebGPU gives half floats and a 1 GiB buffer; Opus-MT, one direction a model (111 to 122 MB,
  Apache-2.0, English-German CC-BY-4.0), English with each language and other pairs through English.
  A language or a pair is offered only where it passed the owner's bar on the kit's golden sets.
  Summaries, questions and drafts are offered in no language yet: a language turns on when both its
  twelve conversations on the CPU (measured, design 25.4) and the browser's half-float run pass.
  Translation: 17 of 30 pairs (chrF at least 50 on a FLORES-200 sample and at most 2 meaning errors in
  our twenty lines, read by Claude; the pairs at the edge are to be read again by a person). A
  capability's state names the models' licences and credits (`credits`), and `web/ai/models/NOTICES.txt`
  (served beside the models) and THIRD_PARTY_NOTICES carry their notices.
- Added, the golden sets every kit measures against (`contracts/fixtures/v2/ai/golden/`): twelve
  conversations in each of six languages with their facts, forbidden words and questions (one with a
  false date planted in a line), a FLORES-200 sample (CC-BY-SA-4.0) and twenty lines of our own, with
  the scoring rules written once in its README and applied to every language alike.
- Changed, the models' manifest takes a text model's `context`, `needs.desktop` and
  `needs.gpuBufferBytes`, a translation model's `prefix` and `pairs`, every model's `upstream`,
  `attribution` and `changes`, and ids with a dot; `ai-usage` takes the capability `assist` and the
  runners `qwen3-1.7b`, `qwen3-4b` and `opus-mt` (the service's lists too).
