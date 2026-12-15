# Changelog

## 0.23.3 - 2026-12-16

A patch release (its Android kit on GitHub Packages alone).

- Fixed, the console: a tenant's host's address (its callbacks; "New tenant" and the operator's
  `host.url`) may be `http://host.docker.internal:<port>`, the machine's bridge as the copies name
  it, as well as `https://`. A host app on the same machine as the service (the first tenant's, a
  second one's such as Wuhuu's) could not be made in the console: outside the local stack it took
  `https://` alone, while the first tenant, imported from `settings.env`, never met that rule. Only
  that name, with its port, no user, password or fragment; every other `http://` address and the
  files' door stay refused.
