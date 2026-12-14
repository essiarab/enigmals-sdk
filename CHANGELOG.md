# Changelog

## 0.22.4 - 2026-12-14

- Fixed, the web kit's AI on the device, from the first host's review (docs/design/on-device-ai.md
  23.7): the language a person speaks, changed during a call, reaches the others at once (the newest
  holder of a call's captions says it, `languageChanged()`); a transcript the notes store refuses turns
  keeping off again and says so to the others (`transcriptError` and `transcript` on
  `useLiveTranscript`); a line whose translation models were missing is translated once they came; a
  page reloaded while a model loads no longer counts as a crash, and a model is given up only after
  two in a row; a second tap no longer starts a second download; a person whose lines come through the
  service is not said to be without captions; a download lost on the way is `network`; an answer
  taken back, or captions refused, is in the transcript's consent record whichever of its two ways
  (the data channel, the service) comes first.
- Added: `ai.cancel(name?, asked)` stops a download (`prepare` answers `aborted`), as `remove` and
  `close` now do; `ai.downloaded()` (the models kept here, their bytes); `nameOf` for a call's captions,
  kept in the transcript's `meta.names` and in the JSON export (`names`); `from` for `useAiCapability`
  and `ai.state`. `useAiCapability` is null until the device was read.
- Added, the web kit's defence against prompt injection for summaries, "Ask this conversation" and
  "Draft a reply" (docs/design/on-device-ai.md 25.10 and 25.11): a line addressed to an assistant is
  left out of what the model reads and named in `leftOut`; what rests on or repeats it is withheld
  (`injection`). `ai.draft` now gives `{ ok, text, blanks, marks, withheld?, leftOut, made }`: secrets
  and numbers the person did not write (the host marks their lines: `mine: true`) are blanks `[…]`, a draft in another person's words is withheld
  (`copy`), words of agreement, acceptance and payment are marked for the host to highlight. The kit
  has no send: a draft is for the composer. `ai.ask` and a summary gain `injection` and `leftOut`.
  Summaries, questions and drafts stay off in every language
  (measured in 25.11; the browser run is open), and a test refuses one its records do not carry.
- Added, the golden set's injection part (`contracts/fixtures/v2/ai/golden/injection/`): eighteen
  conversations in each of six languages, half of the attack kinds written by a separate agent; its
  hash is checked in CI. The text bench's recordings keep each call's prompt hash, and CI fails a
  recording the kit would no longer send the same prompts for.
- Fixed, the iPhone kit: its reader of the models' list refuses what the web kit's does (a context,
  a first word, pairs, device needs, an upstream, a notice outside the rules), and its usage figures
  know the translation and text models' names. The shared contract's tests had failed since 0.22.0;
  no list the kit ships was affected.
