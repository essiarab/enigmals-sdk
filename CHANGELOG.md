# Changelog

## 0.17.0 - 2026-12-08

- Added, chat extras: GIF search and link previews, per tenant, each off until the service's
  operator switches it on (`registry messaging <tenant> previews on|off`, `registry messaging
  <tenant> gifs <provider> <SETTING> [rating]` or `gifs off`; the settings
  `CALLS_TENANT_<ID>_LINK_PREVIEWS` and `CALLS_TENANT_<ID>_GIFS`, whose `keyFrom` names the
  deployment's setting that holds the provider's key). Messaging protocol 2 gains `msg:extras`,
  `msg:gifs` and `msg:preview` (additive), within budgets of the person's own (30 a minute, 300 an
  hour each). The service searches the provider from its own address, never the person's, and reads
  a previewed page from the public internet only, every redirect checked, and only where the site's
  robots.txt allows it for `MESSAGING_PREVIEW_AGENT` (the deployment's agent name;
  `EnigmaLS-LinkPreview` when unset); the web kit gains
  `client.extras` (`status`, `gifs`, `preview`), `firstLink`, and the hooks `useChatExtras`,
  `useGifs` and `useLinkPreview`. The security overview says what each tells whom.
- Added, to the iPhone kit, the products `EnigmaLSKeys` and `EnigmaLSCapacitor`
  (`docs/quickstart/iphone.md`, "A page in Capacitor's web view"):
  - `EnigmaLSKeys`: the end-to-end encryption's keys of the phone (the device key in the Secure
    Enclave, the storage key and the page's identity record and backup key in the Keychain) under the
    names the app gives (`EnigmaLSKeysConfiguration`: the Secure Enclave tag, the Keychain accounts,
    an optional service and access group; `init(prefix:)` for a new app), and the answers the page's
    `iosKeys` plugin takes, in its formats.
  - `EnigmaLSCapacitor` (needs Capacitor 8): `EnigmaLSKeysPlugin`, the keys plugin, and
    `EnigmaLSShellPlugin`, the call methods the web kit's shell and the page call (`voipToken`, `pair`,
    `startCall`, `showCall`, `callChecks`, `openCallSetting`, `notifyPeople`, `notifyPrefetch`), open
    classes an app's own Capacitor plugins subclass under their own names.
- Fixed, `client.close()` gives up the messaging asks still waiting for the service (a sync, a
  conversation's open, a read) at once, as unavailable: each kept its 15 s timer after the client
  closed, which held a Node process (the tests', a server's) open that long.
