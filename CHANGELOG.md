# Changelog

## 0.23.2 - 2026-12-16

A patch release (its Android kit on GitHub Packages alone): the second review's minor points of
0.23.1.

- Changed, `enigmals-deploy.sh readers`: it remembers the readers it gave (`.state/readers`), and
  one of those no longer in `ENIGMALS_REDIS_READERS` is named and removed only by
  `readers prune`; an empty list removes nothing without it. A `*-reader` user it did not give
  (made by hand) is never removed. A Redis that does not answer the admin user's list of users (a
  wrong admin password) stops it, whatever the list says.
- Fixed, a screen share said after its call ended started nothing (it made the call's shares' key
  again for 12 hours).
- Docs: the refusal `busy` (a group's change others kept making at that moment) is a page's "try
  again", as `unavailable` (docs/guide.md, web-client.md).
