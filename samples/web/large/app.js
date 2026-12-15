// The large-group sample (docs/guide.md, "A group of 256"): a class of 256 people on the kit's React
// hooks of release 0.23.0, with the page's own elements and words. No JSX, so that it runs with no
// build: `h` is React's createElement. The service and the engines here are stand-ins in the page
// (./standIn.js); on the local stack a page makes its client with `connection.io` and the engine's
// tab, and its call engine with `createCallEngine`, and nothing below changes.
//
// What it shows, phone first (390 x 844): the chat (2,000 lines drawn a screen at a time, who is
// typing, @mentions, "Seen by" on a message, a group call's bubble, the catch-up's count), the
// roster (searched by name, the owner and admins first, each row's actions), the settings and
// roles, a conversation's notifications, and the call's picker.
import { createElement as h, memo, useCallback, useEffect, useMemo, useState } from 'react';
import { createRoot } from 'react-dom/client';
import { createClient, foldCallLines, MUTE_FOR } from '/web/client/dist/index.js';
import {
  EnigmaLSProvider, useCallPicker, useConversation, useGroup, useGroupMembers, useMentions, useNotifySetting, usePeople, usePresence, useReads, useTyping, useWindowRows
} from '/web/client/dist/react.js';
import { useGroupCall } from '/web/calls/engine/dist/react.js';
import { GROUP, KEY, ME, lookup, standInCallEngine, standInEngine, standInService } from './standIn.js';

const LINE = 80;
const ROW = 56;
const nameOr = (person, fallback = '…') => (person ? person.name : fallback);
const initials = (person) => (person ? person.name.split(' ').slice(0, 2).map((part) => part[0]).join('') : '');
const timeOf = (at) => new Date(at).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
const listOf = (names) => (names.length <= 1 ? names.join('') : `${names.slice(0, -1).join(', ')} and ${names.at(-1)}`);

function Avatar({ person }) {
  return h('span', { className: 'avatar', 'aria-hidden': true }, initials(person));
}

// The call engine (a stand-in here; a real page's `createCallEngine`)
const calls = standInCallEngine();
const ASKING = { asking: 'Asked…', 'no-answer': 'No answer: ask again', full: 'The call is full' };

/** A group call's bubble: started, or ended with who and how long; Ask to join while it runs. */
function CallBubble({ call, people }) {
  const group = useGroupCall(calls, GROUP);
  const by = nameOr(people[call.by], 'Someone');
  if (call.state === 'ended') {
    const minutes = Math.max(1, Math.round((call.seconds ?? 0) / 60));
    const who = listOf((call.people ?? []).map((id) => nameOr(people[id], 'someone').split(' ')[0]));
    return h('div', { className: 'bubble call' }, h('strong', null, 'Call ended'), h('span', null, `${minutes} min${who ? `, ${who}` : ''}`));
  }
  const running = group.call && group.call.callId === call.callId;
  return h('div', { className: 'bubble call live' },
    h('strong', null, `${by} started a call`),
    running && h('span', null, `${group.call.people} in the call`),
    running && h('button', { onClick: () => group.ask(), disabled: group.state === 'asking' || group.state === 'full' }, ASKING[group.state] ?? 'Ask to join'));
}

const Line = memo(function Line({ line, person, people, mine, onDetails }) {
  if (line.call) return h('li', { className: 'line system', style: { height: LINE } }, h(CallBubble, { call: line.call, people }));
  return h('li', { className: `line${mine ? ' mine' : ''}`, style: { height: LINE } },
    h('button', { className: 'bubble', onClick: () => onDetails(line), 'aria-label': `Message from ${nameOr(person)}; details` },
      !mine && h('span', { className: 'who' }, nameOr(person)),
      h('span', { className: 'text' }, line.content?.text ?? '…'),
      h('span', { className: 'time' }, timeOf(line.at))));
});

/** "Seen by 41": asked when the details open, a page of who at a time. */
function SeenBy({ conv, line, onClose }) {
  const reads = useReads(conv, line.id, { open: true });
  const people = usePeople(reads.readers.map((one) => one.user));
  return h(Sheet, { title: 'Message details', onClose },
    h('p', null, reads.count === null ? 'Asking who read it…' : `Seen by ${reads.count} of ${reads.of}`),
    h('ul', { className: 'plain' }, reads.readers.map((one) => h('li', { key: one.user }, h(Avatar, { person: people[one.user] }), ' ', nameOr(people[one.user])))),
    reads.more && h('button', { onClick: reads.loadMore, disabled: reads.loading }, 'More'),
    reads.error && h('p', { className: 'status' }, `Not asked (${reads.error})`));
}

function Sheet({ title, onClose, children, full = false }) {
  useEffect(() => {
    const escape = (event) => event.key === 'Escape' && onClose();
    addEventListener('keydown', escape);
    return () => removeEventListener('keydown', escape);
  }, [onClose]);
  return h('div', { className: 'scrim', onClick: (event) => event.target === event.currentTarget && onClose() },
    h('section', { className: `sheet${full ? ' full' : ''}`, role: 'dialog', 'aria-modal': true, 'aria-label': title },
      h('header', null, h('h2', null, title), h('button', { className: 'close', onClick: onClose, 'aria-label': 'Close' }, '×')),
      children));
}

function Chat({ conv, onSeen }) {
  const thread = useConversation({ key: KEY });
  const typing = useTyping(conv);
  const [text, setText] = useState('');
  const mentions = useMentions(conv, text);
  const lines = useMemo(() => foldCallLines(thread.records.filter((line) => line.kind === 'message' || line.kind === 'system')), [thread.records]);
  const rows = useWindowRows(lines.length, { rowHeight: LINE });
  const shown = lines.slice(rows.start, rows.end);
  const ids = useMemo(() => [...new Set(shown.flatMap((line) => [line.from, line.call?.by, ...(line.call?.people ?? [])]).filter(Boolean))], [shown]);
  const people = usePeople([...ids, ...typing.typing]);
  // The newest line in view, and kept in view as lines come while the person is at the end
  const [box, setBox] = useState(null);
  const [atEnd, setAtEnd] = useState(true);
  const listRef = useCallback((element) => {
    rows.ref(element);
    setBox(element);
  }, [rows.ref]);
  useEffect(() => {
    if (box && atEnd) box.scrollTop = box.scrollHeight;
  }, [box, lines.length, atEnd]);
  const scrolled = (event) => {
    rows.onScroll(event);
    const element = event.currentTarget;
    setAtEnd(element.scrollTop + element.clientHeight >= element.scrollHeight - LINE);
  };
  const send = async (event) => {
    event.preventDefault();
    if (!text.trim()) return;
    const to = mentions.to;
    setText('');
    mentions.reset();
    await thread.send({ v: 1, t: 'text', text: text.trim() }, { to });
  };
  const typingLine = typing.count === 0 ? '' : typing.names.length
    ? `${listOf(typing.names.map((id) => nameOr(people[id], 'Someone')))} ${typing.count === 1 ? 'is' : 'are'} typing…`
    : `${typing.count} people are typing…`;
  return h('div', { className: 'chat' },
    thread.behind > 0 && h('p', { className: 'catching', role: 'status' }, `Catching up: ${thread.behind} messages left`),
    h('ol', {
      className: 'lines virtual',
      ref: listRef,
      onScroll: scrolled,
      'aria-label': 'Messages'
    },
    h('li', { style: { height: rows.before }, 'aria-hidden': true }),
    shown.map((line) => h(Line, { key: line.id, line, person: people[line.from], people: line.call ? people : null, mine: line.from === ME, onDetails: onSeen })),
    h('li', { style: { height: rows.after }, 'aria-hidden': true })),
    h('p', { className: 'typing', 'aria-live': 'polite' }, typingLine),
    mentions.active && mentions.matches.length > 0 && h('ul', { className: 'mentions', role: 'listbox', 'aria-label': 'People to mention' },
      mentions.matches.map(({ id, person }) => h('li', { key: id, role: 'option' },
        h('button', { onClick: () => setText(mentions.choose(id)?.text ?? text) }, h(Avatar, { person }), ' ', person.name)))),
    h('form', { className: 'compose', onSubmit: send },
      h('input', { value: text, onChange: (event) => setText(event.target.value), placeholder: 'A message (@ to mention)', 'aria-label': 'Message' }),
      h('button', { disabled: !thread.sendable }, 'Send')));
}

const MemberRow = memo(function MemberRow({ row, person, status, powers, onPick }) {
  const badge = row.role === 'owner' ? 'Owner' : row.role === 'admin' ? 'Admin' : row.state === 'invited' ? 'Asked' : row.quiet ? 'Read-only' : '';
  const actions = powers.remove(row.id) || powers.quiet(row.id) || (powers.roles && row.id !== ME);
  return h('li', { className: 'member', style: { height: ROW } },
    h(Avatar, { person }),
    h('span', { className: 'name' }, nameOr(person), status && h('small', null, status === 'in_call' ? 'In a call' : status === 'online' ? 'Online' : '')),
    badge && h('span', { className: 'badge' }, badge),
    actions && h('button', { className: 'more', onClick: () => onPick(row), 'aria-label': `Actions for ${nameOr(person)}` }, '⋯'));
});

function Members({ onPick }) {
  const [query, setQuery] = useState('');
  const roster = useGroupMembers(GROUP, { query });
  const { powers } = useGroup(GROUP);
  const rows = useWindowRows(roster.rows.length, { rowHeight: ROW });
  const shown = roster.rows.slice(rows.start, rows.end);
  useEffect(() => roster.show(rows.start, rows.end), [roster.show, rows.start, rows.end]);
  const { statuses } = usePresence(shown.map((row) => row.id));
  return h('div', { className: 'members' },
    h('input', { type: 'search', value: query, onChange: (event) => setQuery(event.target.value), placeholder: 'Search members', 'aria-label': 'Search members' }),
    roster.searching && h('p', { className: 'status' }, 'Searching…'),
    h('ul', { className: 'roster virtual', ref: rows.ref, onScroll: rows.onScroll, 'aria-label': `${roster.count} members` },
      h('li', { style: { height: rows.before }, 'aria-hidden': true }),
      shown.map((row) => h(MemberRow, { key: row.id, row, person: roster.person(row.id), status: statuses[row.id]?.s, powers, onPick })),
      h('li', { style: { height: rows.after }, 'aria-hidden': true })));
}

/** A member's actions, as the person's place allows them (the service decides). */
function MemberActions({ row, onClose }) {
  const group = useGroup(GROUP);
  const people = usePeople([row.id]);
  const [problem, setProblem] = useState(null);
  const run = async (action) => {
    const outcome = await action();
    if (outcome.ok) onClose();
    else setProblem(outcome.code);
  };
  return h(Sheet, { title: nameOr(people[row.id]), onClose },
    h('div', { className: 'actions' },
      group.powers.roles && h('button', { onClick: () => run(() => group.setRole(row.id, row.role === 'admin' ? 'member' : 'admin')) }, row.role === 'admin' ? 'Remove as admin' : 'Make admin'),
      group.powers.quiet(row.id) && h('button', { onClick: () => run(() => group.quiet(row.id, !row.quiet)) }, row.quiet ? 'Let them send' : 'Make read-only'),
      group.powers.remove(row.id) && h('button', { className: 'danger', onClick: () => run(() => group.remove(row.id)) }, row.state === 'invited' ? 'Take back the invitation' : 'Remove from the group')),
    problem && h('p', { className: 'status' }, `Not done (${problem})`));
}

function Settings() {
  const { group, settings, powers, admins, set } = useGroup(GROUP);
  const people = usePeople(admins);
  if (!group) return h('p', { className: 'status' }, 'Reading the group…');
  const choice = (label, field) => h('fieldset', null,
    h('legend', null, label),
    ['admins', 'members'].map((value) => h('label', { key: value, className: 'radio' },
      h('input', { type: 'radio', name: field, checked: settings?.[field] === value, disabled: !powers.settings, onChange: () => set({ [field]: value }) }),
      value === 'admins' ? ' Only admins' : ' Everyone')));
  return h('div', { className: 'settings' },
    choice('Who can add people', 'invite'),
    choice('Who can send messages', 'send'),
    h('fieldset', null, h('legend', null, `Admins (${admins.length} of 20)`),
      h('ul', { className: 'plain' }, admins.map((id) => h('li', { key: id }, h(Avatar, { person: people[id] }), ' ', nameOr(people[id]))))),
    !powers.settings && h('p', { className: 'status' }, 'Only the owner changes these.'));
}

function Notifications({ conv, onClose }) {
  const notify = useNotifySetting(conv);
  const options = [['all', 'All messages'], ['mentions', 'Mentions and replies'], ['off', 'Off']];
  return h(Sheet, { title: 'Notifications', onClose },
    h('div', { role: 'radiogroup', 'aria-label': 'Notifications', className: 'actions' },
      options.map(([mode, label]) => h('button', { key: mode, role: 'radio', 'aria-checked': notify.mode === mode, onClick: () => notify.set(mode) }, `${notify.mode === mode ? '● ' : '○ '}${label}`))),
    h('div', { className: 'actions' },
      h('button', { onClick: () => notify.mute(MUTE_FOR.hours) }, 'Mute for 8 hours'),
      h('button', { onClick: () => notify.mute(MUTE_FOR.week) }, 'Mute for a week'),
      notify.muted && h('button', { onClick: () => notify.mute(null) }, `Unmute (muted until ${new Date(notify.until).toLocaleString()})`)),
    notify.error && h('p', { className: 'status' }, `Not saved (${notify.error})`));
}

/** The call's picker: up to three people, those spoken with last first. */
function Picker({ onClose, onCall }) {
  const [query, setQuery] = useState('');
  const [said, setSaid] = useState('');
  const picker = useCallPicker(GROUP, { query });
  const rows = useWindowRows(picker.rows.length, { rowHeight: ROW });
  const shown = picker.rows.slice(rows.start, rows.end);
  useEffect(() => picker.show(rows.start, rows.end), [picker.show, rows.start, rows.end]);
  const { statuses } = usePresence(shown);
  const chips = usePeople(picker.picked);
  const tap = (id) => {
    const answer = picker.toggle(id);
    setSaid(answer === 'full' ? 'A call holds at most 4 people.' : `${answer === 'picked' ? picker.picked.length + 1 : picker.picked.length - 1} picked`);
  };
  const count = picker.picked.length;
  return h(Sheet, { title: 'Call', onClose, full: true },
    h('p', { className: 'status' }, 'Choose up to 3 people'),
    h('input', { type: 'search', value: query, onChange: (event) => setQuery(event.target.value), placeholder: 'Search', 'aria-label': 'Search people to call' }),
    count > 0 && h('div', { className: 'chips' }, picker.picked.map((id) => h('button', { key: id, className: 'chip', onClick: () => tap(id), 'aria-label': `Remove ${nameOr(chips[id])}` }, `${nameOr(chips[id])} ×`))),
    h('p', { className: said.startsWith('A call') ? 'status' : 'sr', 'aria-live': 'polite' }, said),
    h('ul', { className: 'roster virtual picker', ref: rows.ref, onScroll: rows.onScroll, role: 'listbox', 'aria-multiselectable': true, 'aria-label': 'People to call' },
      h('li', { style: { height: rows.before }, 'aria-hidden': true }),
      shown.map((id) => {
        const on = picker.picked.includes(id);
        const person = picker.person(id);
        const busy = statuses[id]?.s === 'in_call';
        return h('li', { key: id, role: 'option', 'aria-selected': on, className: `member${(picker.full && !on) || busy ? ' dim' : ''}${on ? ' on' : ''}`, style: { height: ROW }, onClick: () => tap(id), tabIndex: 0, onKeyDown: (event) => (event.key === 'Enter' || event.key === ' ') && tap(id) },
          h(Avatar, { person }), h('span', { className: 'name' }, nameOr(person), busy && h('small', null, 'In a call')), h('span', { className: 'check' }, on ? '✓' : ''));
      }),
      h('li', { style: { height: rows.after }, 'aria-hidden': true })),
    h('button', { className: 'primary', disabled: count === 0, onClick: () => onCall(picker.picked) }, count ? `Call ${count} ${count === 1 ? 'person' : 'people'}` : 'Call'));
}

function Group() {
  const { group } = useGroup(GROUP);
  const call = useGroupCall(calls, GROUP);
  const conv = useConversation({ key: KEY }).conv;
  const notify = useNotifySetting(conv);
  const [tab, setTab] = useState(new URLSearchParams(location.search).get('tab') ?? 'chat');
  const [sheet, setSheet] = useState(new URLSearchParams(location.search).get('sheet'));
  const [seen, setSeen] = useState(null);
  const [member, setMember] = useState(null);
  const [calling, setCalling] = useState(null);
  const tabs = [['chat', 'Chat'], ['members', 'Members'], ['settings', 'Settings']];
  return h('main', { className: 'large' },
    h('header', { className: 'top' },
      h('div', null, h('h1', null, group ? group.name : 'Class'), h('p', { className: 'status' }, group ? `${group.count} members` : '…')),
      h('button', { onClick: () => setSheet('notify'), 'aria-label': 'Notifications' }, notify.mode === 'off' || notify.muted ? '🔕' : '🔔'),
      h('button', { className: 'primary', onClick: () => setSheet('call') }, 'Call')),
    calling && h('p', { className: 'catching', role: 'status' }, `Ringing ${calling} ${calling === 1 ? 'person' : 'people'}…`),
    h('nav', { className: 'tabs', role: 'tablist' }, tabs.map(([name, label]) => h('button', { key: name, role: 'tab', 'aria-selected': tab === name, onClick: () => setTab(name) }, label))),
    tab === 'chat' && conv && h(Chat, { conv, onSeen: setSeen }),
    tab === 'members' && h(Members, { onPick: setMember }),
    tab === 'settings' && h(Settings),
    seen && h(SeenBy, { conv, line: seen, onClose: () => setSeen(null) }),
    member && h(MemberActions, { row: member, onClose: () => setMember(null) }),
    sheet === 'notify' && conv && h(Notifications, { conv, onClose: () => setSheet(null) }),
    // The call rings the people picked, and them alone (a group of more than four)
    sheet === 'call' && h(Picker, { onClose: () => setSheet(null), onCall: async (picked) => { setSheet(null); if ((await call.start(picked)).ok) setCalling(picked.length); } }));
}

const client = createClient({
  service: { tenant: 'sample' },
  auth: { user: ME },
  connection: { socket: standInService() },
  engine: { start: () => standInEngine(), createWorker: () => null },
  people: { lookup }
});
createRoot(document.getElementById('root')).render(h(EnigmaLSProvider, { client }, h(Group)));
