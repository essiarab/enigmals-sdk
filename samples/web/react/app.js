// The React sample (docs/guide.md, "The web"): the same app as the plain one, on the kit's React
// hooks. No JSX, so that it runs with no build: `h` is React's createElement. The hooks answer state
// and functions; every element and word is the app's.
import { createElement as h, useEffect, useState } from 'react';
import { createRoot } from 'react-dom/client';
import { createClient } from '/web/client/dist/index.js';
import { EnigmaLSProvider, useConnection, useConversation, useIdentity, useLinks, useMsLeft, useUnread } from '/web/client/dist/react.js';
import { startEngineTab } from '/web/keys/engine/store/leader.js';
import { io } from '/vendor/socket.io.js';
import { sessionOf, dmKey, nameOf, PEOPLE_READY } from '../session.js';
import { deviceWords } from '../device.js';

const people = await PEOPLE_READY;

function SignIn({ onSignIn }) {
  const [me, setMe] = useState(people[0].id);
  return h('fieldset', null,
    h('label', null, 'I am ', h('select', { value: me, onChange: (event) => setMe(event.target.value) }, people.map((person) => h('option', { key: person.id, value: person.id }, person.name)))),
    ' ', h('button', { onClick: () => onSignIn(me) }, 'Sign in'));
}

function Status() {
  const connected = useConnection();
  const identity = useIdentity();
  const { total } = useUnread();
  return h('p', { className: 'status', role: 'status' }, `${connected ? 'Connected' : 'Connecting'}; unread: ${total}; ${deviceWords(identity)}.`);
}

function Conversation({ me, peer }) {
  const thread = useConversation({ key: dmKey(me, peer) });
  const connected = useConnection();
  const [text, setText] = useState('');
  // A conversation opened before the connection came (or while it was away) is asked for again
  useEffect(() => {
    if (connected && thread.status === 'refused') void thread.reopen();
  }, [connected]);
  const [problem, setProblem] = useState(null);
  useEffect(() => {
    if (thread.unread > 0) void thread.markRead();
  }, [thread.unread, thread.records.length]);
  const send = async (event) => {
    event.preventDefault();
    if (!text.trim()) return;
    setText('');
    const sent = await thread.send({ v: 1, t: 'text', text: text.trim() });
    setProblem(sent.ok ? null : sent.code);
  };
  return h('fieldset', null,
    h('ol', { className: 'lines', role: 'log', 'aria-label': 'Messages' },
      thread.records.filter((line) => line.kind === 'message').map((line) => h('li', { key: line.id, className: line.from === me ? 'mine' : '' }, `${nameOf(line.from)}: ${line.content?.text ?? '…'}`)),
      thread.pending.map((pending) => h('li', { key: pending.clientId, className: 'mine' }, `${pending.content?.text ?? ''} (${pending.state === 'failed' ? 'not sent' : 'sending'})`))),
    h('form', { onSubmit: send }, h('input', { value: text, onChange: (event) => setText(event.target.value), placeholder: 'A message', 'aria-label': 'A message' }), ' ', h('button', null, 'Send')),
    problem && h('p', { className: 'status', role: 'alert' }, `Not sent (${problem})`));
}

function MadeLink({ link, token, ownerKey }) {
  const left = useMsLeft(link.msLeft);
  return h('li', null, h('a', { href: `/samples/web/guest.html#${token}${ownerKey ? `.${ownerKey}` : ''}`, target: '_blank' }, 'The link'), ` rings you for ${Math.ceil(left / 1000)} s more, from anyone who opens it`);
}

function Links() {
  const { create } = useLinks();
  const [made, setMade] = useState([]);
  const [problem, setProblem] = useState(null);
  const make = async () => {
    const outcome = await create();
    if (outcome.ok) setMade((before) => [...before, outcome]);
    setProblem(outcome.ok ? null : outcome.code);
  };
  return h('fieldset', null,
    h('button', { onClick: make }, 'Make a call link'),
    h('ul', null, made.map((one) => h(MadeLink, { key: one.token, ...one }))),
    problem && h('p', { className: 'status', role: 'alert' }, `No link (${problem})`));
}

function App() {
  const [client, setClient] = useState(null);
  const [me, setMe] = useState(null);
  const [peer, setPeer] = useState(null);
  useEffect(() => () => client?.close(), [client]);
  const signIn = async (user) => {
    let session = await sessionOf(user);
    setClient(createClient({
      service: session.service,
      auth: { user, token: () => session.token, refresh: async () => { session = await sessionOf(user); } },
      connection: { io },
      engine: { start: startEngineTab, createWorker: () => new Worker('/web/keys/engine/store/entry.js', { type: 'module' }) }
    }));
    setMe(user);
    setPeer(people.find((person) => person.id !== user).id);
  };
  if (!client) return h('div', null, h('h1', null, 'React'), h(SignIn, { onSignIn: signIn }));
  return h(EnigmaLSProvider, { client },
    h('h1', null, 'React'),
    h(Status),
    h('label', null, 'Write to ', h('select', { value: peer, onChange: (event) => setPeer(event.target.value) },
      people.filter((person) => person.id !== me).map((person) => h('option', { key: person.id, value: person.id }, person.name)))),
    h(Conversation, { key: peer, me, peer }),
    h(Links));
}

createRoot(document.getElementById('root')).render(h(App));
