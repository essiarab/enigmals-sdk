# Changelog

## 0.24.4 - 2026-12-23

The service alone: the kits are those of 0.24.3, unchanged.

- Fixed, the service: every tenant's files went to the first tenant's address. A page may only send to its own site,
  so in the app of any other tenant no picture, file or voice message could be sent ("This is not available right
  now"). Each tenant has its own files' door now, for sending and for reading, and a change of it holds at once.
- Added, the operator: `registry messaging <tenant> files <address>|off` sets it. A copy says in its log at its start
  which tenant with messaging has none.
- Changed, the library: `createFiles` takes `door` as a function of the tenant, and the platform's `media.sign` is
  given the tenant.
