// A made-up service and encryption engine inside the page, for the large-group sample
// (docs/guide.md, "A group of 256"): a class of 256 made-up people, its chat of 2,000 lines, and
// what the service answers of release 0.23.0's events (a group read a page at a time, who read a
// message, a member's notifications, roles and settings, watching). It lets the screens be seen
// and tried with no stack; on the local stack the same page runs on the real service (the same
// `createClient`, with `connection.io` and the engine's tab in place of these two).
// Nothing here is the kit: a host's app never writes this.

const FIRST = ['Ana', 'Ben', 'Cleo', 'Dan', 'Eve', 'Femi', 'Gus', 'Hana', 'Ivo', 'Jun', 'Kai', 'Lena', 'Milo', 'Nora', 'Omar', 'Pia'];
const LAST = ['Example', 'Sample', 'Doe', 'Roe', 'Moe', 'Fixture', 'Placeholder', 'Testa', 'Demo', 'Mock', 'Stub', 'Fake', 'Dummy', 'Proto'];
const pad = (n) => String(n).padStart(3, '0');

/** The 256 made-up people: `p000` is the person signed in, the class's owner. */
export const PEOPLE = Array.from({ length: 256 }, (_, at) => ({ id: `p${pad(at)}`, name: `${FIRST[at % FIRST.length]} ${LAST[Math.floor(at / FIRST.length) % LAST.length]}${at >= FIRST.length * LAST.length ? ` ${at}` : ''}` }));
export const ME = PEOPLE[0].id;
export const GROUP = 'class-4b';
export const KEY = `group:${GROUP}`;
const CONV = 'conv-class-4b';
const LINES = 2000;
const START = Date.UTC(2026, 11, 14, 7, 0);
const WORDS = ['Is the trip on Friday?', 'Yes, at 9:00 by the school gate.', 'Please bring a packed lunch.', 'Thanks!', 'Who has the reading list?', 'It is on the board.', 'Can someone share the photos?', 'Great idea 👍', 'See you tomorrow.', 'The meeting moved to Thursday at 18:30, in the hall next to the library; parents of the new pupils are welcome too.'];

/** The host's lookup of names and pictures (`ClientConfig.people`), with a little delay, as a network has. */
export const lookup = (ids) => new Promise((resolve) => {
  setTimeout(() => resolve(Object.fromEntries(ids.map((id) => [id, PEOPLE.find((person) => person.id === id) ?? null]))), 120);
});

/** The made-up chat: 2,000 lines from people of the class, and a group call that ended. */
function lines() {
  const out = [];
  for (let seq = 1; seq <= LINES; seq += 1) {
    const from = PEOPLE[(seq * 37) % PEOPLE.length].id;
    const at = START - (LINES - seq) * 60000;
    if (seq === LINES - 40) {
      out.push({ id: `l${seq}`, seq, from: null, device: null, at, kind: 'system', state: 'ok', system: { type: 'group-call', data: { callId: 'call-1', by: PEOPLE[3].id, state: 'started' } } });
    } else if (seq === LINES - 20) {
      out.push({ id: `l${seq}`, seq, from: null, device: null, at, kind: 'system', state: 'ok', system: { type: 'group-call', data: { callId: 'call-1', by: PEOPLE[3].id, state: 'ended', people: [PEOPLE[3].id, PEOPLE[5].id, PEOPLE[9].id], seconds: 720 } } });
    } else if (seq === LINES - 2) {
      out.push({ id: `l${seq}`, seq, from: null, device: null, at, kind: 'system', state: 'ok', system: { type: 'group-call', data: { callId: 'call-2', by: PEOPLE[7].id, state: 'started' } } });
    } else {
      out.push({ id: `l${seq}`, seq, from, device: 'd1', at, kind: 'message', state: 'ok', t: 'text', content: { v: 1, t: 'text', text: WORDS[seq % WORDS.length] } });
    }
  }
  return out;
}

/** The made-up service, as the socket the client is given (`connection.socket`). */
export function standInService() {
  const handlers = new Map();
  const group = {
    id: GROUP, key: KEY, name: 'Class 4B parents', creator: ME, createdAt: START,
    mine: { state: 'joined', by: null, invitedAt: START, role: 'owner' },
    admins: [PEOPLE[1].id, PEOPLE[2].id],
    settings: { invite: 'admins', send: 'members' },
    members: PEOPLE.map((person, at) => ({ id: person.id, state: at === 255 ? 'invited' : 'joined', ...(at === 1 || at === 2 ? { role: 'admin' } : {}), ...(at === 13 ? { quiet: true } : {}) }))
  };
  const counted = () => group.members.filter((row) => row.state === 'joined').length;
  // Everyone has read some way: the older their row, the further
  const reads = new Map(PEOPLE.map((person, at) => [person.id, at % 7 === 0 ? LINES - 30 : LINES - (at % 5) * 3]));
  let notify = { mode: 'all', until: null };
  const conversation = () => ({
    id: CONV, key: KEY, kind: 'group', context: null, seq: LINES, rev: LINES, epoch: 4, lastAt: START, changedAt: START, last: { seq: LINES, from: PEOPLE[11].id, kind: 'application', at: START, size: 64 },
    unread: 0, sendable: true, count: counted(),
    members: group.members.filter((row) => row.state === 'joined').map((row) => ({ id: row.id, state: 'in', read: reads.get(row.id) })),
    mine: { read: LINES, from: 0, can: ['send', 'attach', 'moderate'], notify }
  });
  const groupView = () => ({ ...group, count: counted(), admins: [...group.admins], members: [...group.members] });
  const tell = (event, payload) => setTimeout(() => {
    for (const handler of [...(handlers.get(event) ?? [])]) handler(payload);
  }, 30);
  let typingTimer = null;
  const typing = () => {
    const many = 1 + Math.floor(Math.random() * 4);
    for (let at = 0; at < many; at += 1) tell('msg:typing', { conv: CONV, user: PEOPLE[20 + Math.floor(Math.random() * 200)].id, on: true });
  };

  const answers = {
    'msg:sync': () => ({ ok: true, now: START, more: false, conversations: [conversation()] }),
    'conv:open': () => ({ ok: true, conversation: conversation() }),
    'msg:read': ({ seq }) => ({ ok: true, read: seq, unread: 0 }),
    'grp:list': () => ({ ok: true, groups: [{ ...groupView(), members: groupView().members.slice(0, 20) }] }),
    'grp:get': ({ after, limit = 100 }) => {
      // The owner and the admins first, then the others: a page of 100 at a time
      const rows = [...group.members].sort((a, b) => rank(a) - rank(b));
      const from = after ? rows.findIndex((row) => row.id === after) + 1 : 0;
      const page = rows.slice(from, from + limit);
      return { ok: true, group: { ...groupView(), members: page, ...(from + limit < rows.length ? { next: page.at(-1).id } : {}) } };
    },
    'grp:role': ({ user, role }) => {
      group.admins = role === 'admin' ? [...new Set([...group.admins, user])] : group.admins.filter((id) => id !== user);
      group.members = group.members.map((row) => (row.id === user ? { ...row, role: role === 'admin' ? 'admin' : undefined } : row));
      tell('grp:changed', { id: GROUP, action: 'role', user });
      return { ok: true, group: groupView() };
    },
    'grp:set': ({ name, invite, send }) => {
      if (name) group.name = name;
      group.settings = { invite: invite ?? group.settings.invite, send: send ?? group.settings.send };
      tell('grp:changed', { id: GROUP, action: 'set' });
      return { ok: true, group: groupView() };
    },
    'grp:quiet': ({ user, on }) => {
      group.members = group.members.map((row) => (row.id === user ? { ...row, quiet: on || undefined } : row));
      tell('grp:changed', { id: GROUP, action: 'quiet', user });
      return { ok: true, group: groupView() };
    },
    'grp:remove': ({ user }) => {
      group.members = group.members.filter((row) => row.id !== user);
      tell('grp:changed', { id: GROUP, action: 'removed', user });
      return { ok: true, group: groupView() };
    },
    'msg:reads': ({ seq, after, limit = 50 }) => {
      const others = group.members.filter((row) => row.state === 'joined' && row.id !== ME);
      const read = others.filter((row) => reads.get(row.id) >= seq);
      const from = after ? read.findIndex((row) => row.id === after) + 1 : 0;
      const page = read.slice(from, from + limit).map((row) => ({ user: row.id, read: reads.get(row.id) }));
      return { ok: true, count: read.length, of: others.length, reads: page, ...(from + limit < read.length ? { next: page.at(-1).user } : {}) };
    },
    'conv:notify': ({ mode, until }) => {
      notify = { mode, until: until ?? null };
      return { ok: true, notify };
    },
    'conv:watch': ({ on }) => {
      clearInterval(typingTimer);
      typingTimer = on ? setInterval(typing, 4000) : null;
      if (on) typing();
      return { ok: true };
    },
    'presence:of': ({ ids }) => ({ on: true, statuses: Object.fromEntries(ids.map((id) => [id, { s: Number(id.slice(1)) % 11 === 0 ? 'in_call' : Number(id.slice(1)) % 3 === 0 ? 'online' : 'offline' }])) })
  };
  const rank = (row) => (row.id === group.creator ? 0 : group.admins.includes(row.id) ? 1 : 2);

  const socket = {
    connected: true,
    emit(event, payload, ack) {
      const answer = answers[event];
      if (typeof ack === 'function') setTimeout(() => ack(answer ? answer(payload ?? {}) : { ok: true }), 40);
      return socket;
    },
    on(event, handler) {
      if (!handlers.has(event)) handlers.set(event, new Set());
      handlers.get(event).add(handler);
      return socket;
    },
    off(event, handler) {
      handlers.get(event)?.delete(handler);
      return socket;
    }
  };
  return socket;
}

/** The made-up encryption engine (`engine.start`): it shows the chat's lines, sends what the page sends, and catches up once. */
export function standInEngine() {
  const listeners = new Map();
  const fire = (event, data) => {
    for (const listener of [...(listeners.get(event) ?? [])]) listener(data);
  };
  const held = lines();
  let next = LINES + 1;
  let opened = false;
  const methods = {
    start: () => ({ state: 'ready' }),
    status: () => ({ state: 'ready', devices: [] }),
    later: () => [],
    read: () => ({ records: held.slice(-50), more: true }),
    open: () => {
      if (opened) return;
      opened = true;
      // Every line at once (a page of 2,000), and a catch-up that runs down
      setTimeout(() => fire('shown', { conv: CONV, records: held }), 50);
      let left = 1200;
      const step = () => {
        fire('catching-up', { conv: CONV, left });
        if (left > 0) setTimeout(step, 500);
        left = Math.max(0, left - 100);
      };
      step();
    },
    send: (conv, content) => {
      const record = { id: `l${next}`, seq: next, from: ME, device: 'd1', at: Date.now(), kind: 'message', state: 'ok', t: content.t, content };
      next += 1;
      setTimeout(() => fire('shown', { conv, records: [record] }), 10);
      return { message: { id: record.id, conv, seq: record.seq, from: ME, kind: 'application', at: record.at } };
    }
  };
  return {
    call: async (method, ...args) => (methods[method] ? methods[method](...args) : undefined),
    on(event, listener) {
      if (!listeners.has(event)) listeners.set(event, new Set());
      listeners.get(event).add(listener);
      return () => listeners.get(event).delete(listener);
    },
    role: () => 'leader',
    close() {}
  };
}

/**
 * The made-up call engine, for `useGroupCall(engine, groupId)` of the call engine's hooks
 * (/web/calls/engine/dist/react.js): what it shows of the group's calls (the call of the chat's last
 * lines runs, two people in it), a call started with a pick, and an ask to join that is answered
 * after a moment. A real page makes it with `createCallEngine` on its socket; the hook is the same.
 */
export function standInCallEngine() {
  const listeners = new Set();
  let group = { calls: { [GROUP]: { callId: 'call-2', people: 2, live: true } }, ask: null, asked: [] };
  let snapshot = { group };
  const change = (next) => {
    group = { ...group, ...next };
    snapshot = { group };
    for (const listener of [...listeners]) listener();
  };
  return {
    subscribe(listener) {
      listeners.add(listener);
      return () => listeners.delete(listener);
    },
    snapshot: () => snapshot,
    groupCallState: async () => group.calls[GROUP] ?? null,
    async startGroupCall(groupId, { invite }) {
      change({ calls: { ...group.calls, [groupId]: { callId: 'call-3', people: 1, live: true } } });
      return { ok: true, invited: invite };
    },
    async askToJoin(callId) {
      change({ ask: { callId, state: 'asking' } });
      // Someone in the call adds this person: the engine joins, and the call holds one more
      setTimeout(() => {
        const call = group.calls[GROUP];
        change({ ask: null, calls: { ...group.calls, [GROUP]: call ? { ...call, people: call.people + 1 } : null } });
      }, 2500);
      return { ok: true };
    },
    admit: async () => ({ ok: true })
  };
}
