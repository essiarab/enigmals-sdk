# Changelog

## 0.25.3 - 2026-12-23

The service and its command. The kits are those of 0.25.2, unchanged; a tenant has to do nothing.

- Fixed: the calls of a tenant with no Cloudflare key of its own went through the fallback relay (Metered's) alone, whose
  allowance is small, while the console said that they used the deployment's. `registry relay <tenant> turn deployment`
  gives them the deployment's Cloudflare relay, within its free allowance; the console says what is true. **Every tenant
  without a key of its own needs it once** (`registry show <tenant>`: `relay.turn` is null).
- Changed: Metered's relay is given to a call only where Cloudflare's is not (no key, a budget reached, a failure). It was
  given beside it, and a browser takes whichever answers first.
