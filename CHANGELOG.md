# Changelog

## 0.23.5 - 2026-12-20

A patch release (its Android kit on GitHub Packages alone): the security review's second part, and
less work for the service and the web kit. The web kit's interface is as it was; a host app gets its
part by taking this version.

- Changed, groups: one who left or was removed is shown the group as it was at their end, and is told
  only of their own place in it. A direct conversation, and a group one is asked to join, are shown as
  before.
- Changed, budgets: `msg:sync`, and the reads of groups (`grp:list`, `grp:get`), have budgets of their
  own a minute (`rate_limited` past them).
- Security: the key directory's read checks the session and the account as every other door.
- Fixed, `msg:sync`: one taken out of a conversation while their chats are read has the others, not a
  refusal.
- Faster, the service: a message's notifications and a page's first sync read far less of the
  database, and eight queries use the index made for them. The people of a message are notified side
  by side, ten at a time.
- Faster, the web kit: a page that opens writes nothing, and loads no group, for conversations in
  which nothing changed.
- Faster, the web kit: an open conversation is drawn again only for its own changes, not for a message
  in another.
