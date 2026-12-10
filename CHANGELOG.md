# Changelog

## 0.20.2 - 2026-12-10

- Changed, the deploy folder no longer keeps every release's image (15 of them on the first tenant's
  machines by 0.20.1, about 250 MB each, twice on the machine that mirrors). A successful `swap`
  removes the local tags no rollback uses, under both the image's names, keeping the running release,
  the one before it and the `ENIGMALS_IMAGE_KEEP` (2) newest by version; `mirror` does the same,
  keeping the release it mirrored; `prune-images` runs it alone. An image a container uses stays.
- Fixed, one's own picture in a small meeting was loaded again on every render (found by the first
  tenant's nightly check, 10 December 2026). `useCall`'s `showPreview` set the preview element's
  `srcObject` each time it was asked, and a meeting's grid asks on every render: setting `srcObject`,
  even to the stream the element already plays, loads the element anew, so the preview went blank for
  a moment and the browser built its player again, 9 to 16 times per page while three people joined
  (WebKit, measured as the element's `loadstart`). It now sets it only where the element shows
  something else (as the element's own ref does), once per meeting.
