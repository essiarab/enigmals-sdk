// The plain JavaScript sample (docs/guide.md, "The web"): the web kit's client with no framework.
// Every word on the page is the app's; the kit answers state and codes.
import { createClient } from '/web/client/dist/index.js';
import { startEngineTab } from '/web/keys/engine/store/leader.js';
import { io } from '/vendor/socket.io.js';
import { sessionOf, dmKey, nameOf, PEOPLE_READY } from '../session.js';
import { deviceWords } from '../device.js';

const $ = (id) => document.getElementById(id);
const people = await PEOPLE_READY;
for (const person of people) {
  $('me').append(new Option(person.name, person.id));
}

$('start').addEventListener('click', async () => {
  const me = $('me').value;
  let session = await sessionOf(me);
  $('signin').hidden = true;
  $('app').hidden = false;
  for (const person of people.filter((one) => one.id !== me)) $('peer').append(new Option(person.name, person.id));

  // One client per signed-in person: the service's address and tenant and the call token come from
  // the app's own server; the encryption engine runs in its worker, keys made and kept on this device
  const client = createClient({
    service: session.service,
    auth: {
      user: me,
      token: () => session.token,
      refresh: async () => { session = await sessionOf(me); }
    },
    connection: { io },
    engine: {
      start: startEngineTab,
      createWorker: () => new Worker('/web/keys/engine/store/entry.js', { type: 'module' })
    }
  });

  // To try the client from the browser's console
  window.sampleClient = client;

  const status = () => {
    const { connected, encryption } = client.snapshot();
    $('status').textContent = `${connected ? 'Connected' : 'Connecting'}; ${deviceWords(encryption.identity)}.`;
  };
  client.on('connection', status);
  client.encryption.subscribe(status);
  client.on('error', ({ code }) => { $('status').textContent = `Something went wrong (${code})`; });
  // The kit's notes for a problem report (no key, no words of a message)
  client.on('diagnostic', ({ line }) => console.info(line));
  status();

  // The conversation with the person chosen: opened by the app's key, drawn from its snapshot
  let thread = null;
  const draw = () => {
    const view = thread.getSnapshot();
    $('lines').replaceChildren(...view.records.filter((line) => line.kind === 'message').map((line) => {
      const item = document.createElement('li');
      item.className = line.from === me ? 'mine' : '';
      item.textContent = `${nameOf(line.from)}: ${line.content?.text ?? '…'}`;
      return item;
    }), ...view.pending.map((pending) => {
      const item = document.createElement('li');
      item.className = 'mine';
      item.textContent = `${pending.content?.text ?? ''} (${pending.state === 'failed' ? 'not sent' : 'sending'})`;
      return item;
    }));
    if (view.unread > 0) void thread.markRead();
  };
  let off = () => {};
  const openWith = (peer) => {
    off();
    thread?.close();
    thread = client.thread([{ key: dmKey(me, peer) }]);
    off = thread.subscribe(draw);
    draw();
  };
  $('peer').addEventListener('change', () => openWith($('peer').value));
  openWith($('peer').value);
  // A conversation opened before the connection came (or while it was away) is asked for again
  client.on('connection', ({ connected }) => {
    if (connected && thread.getSnapshot().status === 'refused') void thread.reopen();
  });

  $('compose').addEventListener('submit', async (event) => {
    event.preventDefault();
    const text = $('text').value.trim();
    if (!text) return;
    $('text').value = '';
    const sent = await thread.send({ v: 1, t: 'text', text });
    $('problem').textContent = sent.ok ? '' : `Not sent (${sent.code})`;
  });

  // A call link: its token is the kit's; its address on this site is the app's. `ownerKey`, by which the guest's page knows
  // whom it reached, goes after the `#`, which no server is sent
  $('link').addEventListener('click', async () => {
    try {
      const { token, ownerKey, link } = await client.links.create();
      const address = Object.assign(document.createElement('a'), { href: `/samples/web/guest.html#${token}${ownerKey ? `.${ownerKey}` : ''}`, target: '_blank', textContent: 'The link' });
      $('made').replaceChildren(address, ` rings you for ${Math.round(link.msLeft / 60000)} minutes, from anyone who opens it`);
    } catch (err) {
      $('made').textContent = `No link (${err.code || 'failed'})`;
    }
  });
});
