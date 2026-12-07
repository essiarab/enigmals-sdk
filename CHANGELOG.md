# Changelog

## 0.14.0 - 2026-12-07

- Added, the web kit's call media helpers, `@essiarab/enigmals-web/calls/media` (framework-free)
  and `calls/media/react` (hooks), so that a host keeps no copy of its own: the privacy blur filling
  the call engine's `blur` port (`createBlur`, MediaPipe's selfie segmenter through
  `createSegmenterLoader`, the whole frame until it loads and where it cannot run), the noise model
  for voice isolation (`createNoiseSuppressor`, RNNoise in an AudioWorklet, watched until it is
  heard), the devices (`createCallDevices`: the engine's `devices` port and `media.open`, the
  choices in the host's storage under its prefix, a gone device's fallback, the browser's isolation
  first), level meters (`createLevelReader`, `useAudioLevel`), a picture standing still
  (`watchStall`, `useVideoStalled`), picture-in-picture (`usePictureInPicture`, notes the host
  words), the screen kept on (`holdScreenOn`), the camera flip (`useFlipCamera`), the ring's player
  (`createRinger`, the sound and vibration the host's), the device list (`useMediaDevices`), a test
  chime and a page's camera and microphone outside a call (`useLocalMedia`). Their heavy files are
  not in the package, which the release's pack checks: the host serves them and names their
  addresses (one each, or `mediaFilesAt(base)`); `docs/design/call-engine.md` 7.
