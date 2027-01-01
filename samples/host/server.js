// @ts-check
/**
 * The sample host app's server (docs/guide.md): what any app that uses EnigmaLS runs beside its
 * own pages, in about two hundred lines and no framework. A made-up app, tenant `sample` by default,
 * with three made-up people and no accounts: a page "signs in" by choosing one.
 *
 *  1. It signs the person's **call token** (the host kit's `calls/tokens`), which the page hands to
 *     the web kit; the kit sends it to the service, never to this server.
 *  2. It answers the service's **callbacks** of the host interfaces 2.0 (`/internal/call-host/v2/<name>`,
 *     `/internal/msg-host/v2/<name>`), checked by the service's host token: who may call whom
 *     (`authorize`, with the app's own context and no relay limit), who people are (`people`), who
 *     may be in a conversation (`converse`), what a message notification says (`notify`). The words
 *     of a notification are the app's; its ids are its own (opaque to the service).
 *  3. It serves the sample pages and, for them alone, the web kit's modules from this repository
 *     (an app takes them from the npm package `@essiarab/enigmals-web` through its bundler).
 *
 * Settings (environment): SAMPLE_SECRET (the tenant's secret, 32 characters at least, the same as
 * the service's CALLS_TENANT_<ID>_SECRET), ENIGMALS_URL (the service's address the pages use),
 * SAMPLE_TENANT, SAMPLE_PORT. Run it with the local stack: `node samples/stack.js`.
 */
const http = require('http');
const fs = require('fs');
const path = require('path');
const { signAdminToken, signCallToken, verifyHostToken } = require('./kit');

const ROOT = path.resolve(__dirname, '..', '..');

/** The sample's people: made up, with the app's own ids (an id is opaque to the service: 1 to 64 of `A-Z a-z 0-9 _ -`). */
const PEOPLE = Object.freeze([
  { id: 'ada', name: 'Ada Example', lang: 'en' },
  { id: 'ben', name: 'Ben Example', lang: 'nl' },
  { id: 'cleo', name: 'Cleo Example', lang: 'fr' }
]);
// The host interfaces' version the sample speaks, and where the service asks its callbacks
const V = 2;
const CALLBACK = /^\/internal\/(call-host|msg-host)\/v2\/([a-z]+)$/;
/** @typedef {ReadonlyArray<{ id: string, name: string, lang: string }>} People */
const personOf = (/** @type {unknown} */ id, /** @type {People} */ people = PEOPLE) => people.find((person) => person.id === id) || null;

/** The files the pages may load: the sample pages, and the kit's modules as the package lays them out. */
const SERVED = [
  ['/samples/web/', 'samples/web/'],
  ['/web/client/dist/', 'web/client/dist/'],
  ['/web/keys/engine/', 'web/keys/engine/'],
  ['/web/keys/wasm/', 'web/keys/wasm/'],
  // The rooms' kit, which the client's build imports (its HD meetings): JavaScript as published
  ['/web/calls/rooms/', 'web/calls/rooms/'],
  // The call engine's build (its hooks: a large group's call, useGroupCall)
  ['/web/calls/engine/dist/', 'web/calls/engine/dist/'],
  // The screens SDK's build (its frame, samples/web/ui): a package of its own (uiRoot)
  ['/web/ui/dist/', 'dist/']
];
/** The kit's files that are CommonJS: an app's bundler takes them as they are; here they are wrapped. */
const COMMONJS = /^\/(shared\/values|web\/keys\/wasm\/(core|seal))\.js$/;
const TYPES = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.wasm': 'application/wasm', '.json': 'application/json' };

/**
 * A file of an installed package, by its path inside the package (packages that list their entries
 * refuse a deep require).
 * @param {string} name @param {string} file
 */
function packageFile(name, file) {
  let dir = path.dirname(require.resolve(name));
  while (!fs.existsSync(path.join(dir, 'package.json')) || JSON.parse(fs.readFileSync(path.join(dir, 'package.json'), 'utf8')).name !== name) dir = path.dirname(dir);
  return path.join(dir, file);
}

/**
 * React has no ES module build: it is handed to the React sample as one, from its CommonJS files
 * (an app's bundler does this itself).
 * @param {string} file - The CommonJS file.
 * @param {Record<string, string>} imports - require() names, and the module that answers each
 */
function commonJsAsModule(file, imports) {
  const names = Object.keys(require(file)).filter((name) => /^[A-Za-z_$][\w$]*$/.test(name) && name !== 'default');
  const required = Object.entries(imports);
  return [
    ...required.map(([, url], i) => `import dep${i} from '${url}';`),
    'const module = { exports: {} };',
    `const required = { ${required.map(([name], i) => `${JSON.stringify(name)}: dep${i}`).join(', ')} };`,
    '(function (module, exports, require, process) {',
    fs.readFileSync(file, 'utf8'),
    '})(module, module.exports, (name) => required[name], { env: { NODE_ENV: "production" } });',
    'export default module.exports;',
    `export const { ${names.join(', ')} } = module.exports;`
  ].join('\n');
}

const VENDOR = {
  '/vendor/socket.io.js': () => fs.readFileSync(packageFile('socket.io-client', 'dist/socket.io.esm.min.js'), 'utf8'),
  '/vendor/react.js': () => commonJsAsModule(packageFile('react', 'cjs/react.production.js'), {}),
  '/vendor/scheduler.js': () => commonJsAsModule(packageFile('scheduler', 'cjs/scheduler.production.js'), {}),
  '/vendor/react-dom.js': () => commonJsAsModule(packageFile('react-dom', 'cjs/react-dom.production.js'), { react: '/vendor/react.js' }),
  '/vendor/react-dom-client.js': () => commonJsAsModule(packageFile('react-dom', 'cjs/react-dom-client.production.js'), { react: '/vendor/react.js', 'react-dom': '/vendor/react-dom.js', scheduler: '/vendor/scheduler.js' })
};

/**
 * The service's callbacks: what the sample app answers. Everyone may call and write everyone; a
 * call's context is what the page sent (the sample keeps none of its own), no relay limit, no
 * standing notice; the app's pages open at its home (`/`), its locator. Each is given what the
 * service asks, and the app's people.
 */
const CALLBACKS = {
  /** @param {any} ask @param {People} [people] */
  'call-host/authorize': (ask, people = PEOPLE) => {
    const from = personOf(ask.from, people);
    return {
      v: V,
      from: { id: ask.from, name: from ? from.name : 'Guest', img: null, lang: from ? from.lang : 'en', device: null },
      to: ask.to.map((/** @type {string} */ id) => {
        const person = personOf(id, people);
        if (!person || id === ask.from) return { id, allow: false };
        return { id, name: person.name, img: null, lang: person.lang, allow: true, path: '/', peerPath: '/', devices: [] };
      }),
      // Nobody is kept apart here (a block): without this answer nobody can be added to a call
      apart: [],
      context: ask.context ?? null,
      policy: { relay: true, relayLimit: null, keepCaptions: false, serverCaptions: true, translate: false }
    };
  },
  /** @param {any} ask @param {People} [people] */
  'call-host/people': (ask, people = PEOPLE) => ({ v: V, people: people.filter((person) => ask.ids.includes(person.id)).map(({ id, name, lang }) => ({ id, name, img: null, lang, ringable: true })) }),
  'call-host/device': () => null,
  'call-host/translate': () => ({ v: V }),
  /** A direct conversation between two of the sample's people: `dm:<id>:<id>`, the ids in the order of their bytes. @param {any} ask @param {People} [people] */
  'msg-host/converse': (ask, people = PEOPLE) => {
    const ids = /^dm:([A-Za-z0-9_-]{1,64}):([A-Za-z0-9_-]{1,64})$/.exec(ask.key);
    if (!ids || ids[1] >= ids[2] || !personOf(ids[1], people) || !personOf(ids[2], people) || ![ids[1], ids[2]].includes(ask.from)) return { v: V, allow: false };
    return {
      v: V, allow: true, key: ask.key, kind: 'direct', pair: [ids[1], ids[2]],
      members: [ids[1], ids[2]].map((id) => ({ id, state: 'in', can: ['send', 'attach'], from: 'start' })),
      context: null, policy: { maxMembers: 2, leaseS: 86400 }, rosterRev: 1
    };
  },
  /** The groups the service keeps: the sample's people may be in any together, and nobody else. @param {any} ask @param {People} [people] */
  'msg-host/group': (ask, people = PEOPLE) => ({ v: V, allow: [ask.from, ...(ask.add ?? [])].every((/** @type {string} */ id) => personOf(id, people)) }),
  /** A message notification, in the app's own words. @param {any} ask @param {People} [people] */
  'msg-host/notify': (ask, people = PEOPLE) => {
    const from = personOf(ask.from, people);
    return { v: V, people: ask.to.map((/** @type {string} */ id) => ({ id, allow: true, title: from ? from.name : 'Sample', body: 'New message', url: '/', tag: `chat-${ask.conv}` })) };
  }
};

/**
 * @param {http.ServerResponse} res @param {number} status @param {unknown} body
 */
const json = (res, status, body) => {
  res.writeHead(status, { 'content-type': 'application/json', 'cache-control': 'no-store' });
  res.end(body === null ? '' : JSON.stringify(body));
};

/**
 * Where the kit's files are served from: this repository's own folders, or, in the public SDK
 * repository (which holds the samples but not the kit's code), the web kit's installed package,
 * which keeps the same layout (web/..., shared/...).
 * @param {string} [root] - The folder that holds samples/.
 * @param {(name: string) => string} [find] - The folder of an installed package.
 */
function kitRoot(root = ROOT, find = (name) => packageFile(name, '')) {
  return fs.existsSync(path.join(root, 'web', 'keys', 'engine')) ? root : find('@essiarab/enigmals-web');
}

/**
 * Where the screens SDK's files are: this repository's web/ui, or its installed package; null where it is
 * not installed (only its own sample needs it).
 * @param {string} [root] @param {(name: string) => string} [find]
 * @returns {string|null}
 */
function uiRoot(root = ROOT, find = (name) => packageFile(name, '')) {
  const own = path.join(root, 'web', 'ui');
  if (fs.existsSync(path.join(own, 'tools'))) return own;
  try {
    return find('@essiarab/enigmals-ui');
  } catch {
    return null;
  }
}

/** Where the files' door is, on the app's address as on the service's. */
const FILES = '/api/msg/v1/';
/** @param {http.IncomingMessage} req @param {http.ServerResponse} res @param {string} serviceUrl */
function passOn(req, res, serviceUrl) {
  const { host: _host, ...headers } = req.headers;
  const asked = http.request(new URL(String(req.url), serviceUrl), { method: req.method, headers }, (answer) => {
    res.writeHead(Number(answer.statusCode), answer.headers);
    answer.pipe(res);
  });
  asked.on('error', () => (res.headersSent ? res.destroy() : json(res, 502, { msg: 'The service did not answer' })));
  req.pipe(asked);
}

/** @param {http.IncomingMessage} req @returns {Promise<any>} */
const bodyOf = (req) => new Promise((resolve, reject) => {
  const parts = /** @type {Buffer[]} */ ([]);
  req.on('data', (part) => parts.push(part));
  req.on('end', () => {
    try {
      resolve(JSON.parse(Buffer.concat(parts).toString('utf8') || '{}'));
    } catch (err) {
      reject(err);
    }
  });
  req.on('error', reject);
});

/**
 * The sample host's server.
 * @param {{ tenant: string, secret: string, serviceUrl: string, kit?: string, ui?: string|null, people?: People, callbacks?: Partial<Record<keyof typeof CALLBACKS, (ask: any, people?: People) => unknown>> }} settings -
 *   `kit`, `ui`: the folders the web kit's and the screens SDK's files are served from (kitRoot, uiRoot).
 *   `people`, `callbacks`: an app with other people, or with rules of its own in place of one of the sample's.
 */
function createSampleHost({ tenant, secret, serviceUrl, kit = kitRoot(), ui = uiRoot(), people = PEOPLE, callbacks = {} }) {
  const answers = { ...CALLBACKS, ...callbacks };
  if (!/^[a-z0-9]{2,20}$/.test(tenant)) throw new Error('sample host: the tenant is 2 to 20 lower-case letters and digits');
  if (typeof secret !== 'string' || secret.length < 32) throw new Error('sample host: SAMPLE_SECRET of 32 characters at least is needed');
  if (!serviceUrl) throw new Error('sample host: ENIGMALS_URL is needed');
  const record = { id: tenant, secret };
  const tenants = { get: (/** @type {string} */ id) => (id === tenant ? /** @type {any} */ (record) : null) };

  return http.createServer(async (req, res) => {
    const url = new URL(String(req.url), 'http://sample.localhost');
    try {
      // The service's callbacks, with its host token
      const callback = CALLBACK.exec(url.pathname);
      if (callback && req.method === 'POST') {
        if (!verifyHostToken(tenants, String(req.headers.authorization || '').replace(/^Bearer /, ''))) return json(res, 401, { msg: 'Not the service' });
        const answer = answers[/** @type {keyof typeof CALLBACKS} */ (`${callback[1]}/${callback[2]}`)];
        if (!answer) return json(res, 404, { msg: 'Not found' });
        const said = answer(await bodyOf(req), people);
        return json(res, said === null ? 404 : 200, said);
      }
      // The files' door, on the app's own address: sealed bytes passed on to the service, as a load balancer does
      if (url.pathname.startsWith(FILES)) return passOn(req, res, serviceUrl);
      // A person gives up their old messages (no device and no backup left): the app allows them new keys. A
      // real app asks for their password or passkey again first; the sample has none to ask for
      if (url.pathname === '/start-again' && req.method === 'POST') {
        const person = personOf(url.searchParams.get('as'), people);
        if (!person) return json(res, 404, { msg: 'No such person' });
        const allowed = await fetch(new URL('/internal/keys/v2/identity/reset', serviceUrl), {
          method: 'POST', headers: { 'content-type': 'application/json', authorization: `Bearer ${signAdminToken(/** @type {any} */ (record))}` }, body: JSON.stringify({ v: V, user: person.id })
        });
        return json(res, allowed.ok ? 200 : 502, {});
      }
      if (req.method !== 'GET') return json(res, 405, { msg: 'Not allowed' });
      // What any page of the app knows: the service's address, the tenant, the people
      if (url.pathname === '/config') return json(res, 200, { service: { url: serviceUrl, tenant }, people });
      // "Signing in": the person chosen, their call token, the service's address and the tenant
      if (url.pathname === '/session') {
        const person = personOf(url.searchParams.get('as'), people);
        if (!person) return json(res, 404, { msg: 'No such person' });
        return json(res, 200, { service: { url: serviceUrl, tenant }, user: person.id, token: signCallToken(/** @type {any} */ (record), { user: person.id, sid: `sample-${person.id}` }), people });
      }
      if (url.pathname === '/') {
        res.writeHead(302, { location: '/samples/web/' });
        return res.end();
      }
      const vendor = VENDOR[/** @type {keyof typeof VENDOR} */ (url.pathname)];
      if (vendor) {
        const text = vendor();
        res.writeHead(200, { 'content-type': TYPES['.js'] });
        return res.end(text);
      }
      // The kit's CommonJS files (the values protocol 2 shares, the core's interfaces), which require
      // nothing, handed to the page as modules
      if (COMMONJS.test(url.pathname) && fs.existsSync(path.join(kit, url.pathname))) {
        const text = commonJsAsModule(path.join(kit, url.pathname), {});
        res.writeHead(200, { 'content-type': TYPES['.js'] });
        return res.end(text);
      }
      const served = SERVED.find(([prefix]) => url.pathname.startsWith(prefix));
      const base = served && served[1].startsWith('samples/') ? ROOT : served && served[0] === '/web/ui/dist/' ? ui : kit;
      const file = served && base ? path.join(base, served[1], url.pathname.slice(served[0].length) || 'index.html') : null;
      if (!file || !file.startsWith(path.join(/** @type {string} */ (base), /** @type {string[]} */ (served)[1])) || !fs.existsSync(file)) return json(res, 404, { msg: 'Not found' });
      const shown = fs.statSync(file).isDirectory() ? path.join(file, 'index.html') : file;
      res.writeHead(200, { 'content-type': TYPES[/** @type {keyof typeof TYPES} */ (path.extname(shown))] || 'application/octet-stream' });
      return fs.createReadStream(shown).pipe(res);
    } catch (err) {
      return json(res, 500, { msg: String(/** @type {any} */ (err).message) });
    }
  });
}

module.exports = { createSampleHost, kitRoot, uiRoot, PEOPLE, CALLBACKS };

if (require.main === module) {
  const port = Number(process.env.SAMPLE_PORT || 5098);
  createSampleHost({ tenant: process.env.SAMPLE_TENANT || 'sample', secret: String(process.env.SAMPLE_SECRET || ''), serviceUrl: String(process.env.ENIGMALS_URL || '') })
    .listen(port, () => console.log(`sample host: http://localhost:${port}/`));
}
