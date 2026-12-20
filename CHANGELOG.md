# Changelog

## 0.23.4 - 2026-12-20

A patch release (its Android kit on GitHub Packages alone): a security review of the service. No
protocol, host interface or kit changes; nothing for a host app to do, but that its callbacks answer
at their own address (no redirect).

- Security, link previews (where a tenant has them on): the service does less work on what a site
  sends, keeps less of it, and follows robots.txt more closely (RFC 9309: its first 500 KiB; one that
  breaks off refuses). An address of more than 2,000 characters, as it is asked, has no preview.
- Security, HD rooms: stricter checks on a room's key messages, and less of them kept. A person's
  commits are taken one at a time (`rate_limited` past four waiting).
- Changed, HD rooms: a person is in one at a time. Joining one leaves any other they were still
  admitted to or waiting at, their call lock there lapsed (`room.left`, `how: 'left'`).
- Security, the callbacks: a redirect is not followed, and an answer is read to 1 MB. Web push and the
  host check the same.
- Fixed, groups of more than 20: typing and read marks stop at once for a member who is no longer in
  the group.
- Changed, budgets: a `conv:open` that asks the host or is refused, and a group's changes (an answer,
  a leave, a removal, a role, a setting, a read-only mark), take the person's budget of changes, 120
  a minute (`rate_limited` past it). A member's own open conversation takes none.
- For a deploy, one copy after the other: a page that reconnects to an HD room on the copy of before,
  after the new one took a commit, joins the room's group again (its answer `gone`), as for a commit
  no longer kept. No setting is new.
