#!/usr/bin/env node
// TitanDeck on the cart: serves the keys to the Pi's own screen and does what
// they ask. Listens on this Pi only (127.0.0.1): nothing on the show network
// can reach it, and the pairing with TitanDeck Host never leaves it.
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { Engine } from './src/engine.js';
import { Host } from './src/host.js';
import { Store } from './src/store.js';
import { Titan } from './src/titan.js';

const PUBLIC = path.join(path.dirname(fileURLToPath(import.meta.url)), 'public');
const FILES = { '/': ['index.html', 'text/html'], '/app.js': ['app.js', 'text/javascript'], '/style.css': ['style.css', 'text/css'] };
const PING = 2000;
const MAX_BODY = 2_000_000;

class Refused extends Error {
  constructor(status, message) { super(message); this.status = status; }
}

/** Starts the service. Resolves {server, engine, port, stop}. */
export async function start({ port = 4440, folder, titanPorts, log = console.log }) {
  const engine = new Engine({ store: new Store(folder), host: new Host(), titan: new Titan(titanPorts), log });
  const pages = new Map();   // client id -> its event stream
  let lastSent = null;

  const tell = (response, event, data) => response.write(`event: ${event}\ndata: ${data}\n\n`);
  engine.on('changed', () => {
    const state = JSON.stringify(engine.snapshot());
    if (state === lastSent) return;
    lastSent = state;
    for (const response of pages.values()) tell(response, 'state', state);
  });
  engine.on('openSettings', (client) => { if (pages.has(client)) tell(pages.get(client), 'settings', '{}'); });
  const ping = setInterval(() => { for (const response of pages.values()) tell(response, 'ping', '{}'); }, PING);

  const posts = {
    press: (body) => {
      // A press from a page that can't be told about it can't be let go of either.
      if (!pages.has(body.client)) throw new Refused(409, 'This page has lost touch with the service');
      return engine.press(body);
    },
    release: (body) => engine.release(body.id),
    holding: (body) => engine.holding(Array.isArray(body.ids) ? body.ids : []),
    unlock: () => engine.unlock(),
    lock: (body) => engine.lock(String(body.why ?? 'asked to').slice(0, 60)),
    views: (body) => { engine.deck.setViews(Number(body.count) || 1); engine.changed(); },
    dismiss: () => engine.dismiss(),
    settings: (body) => engine.set(body),
    pair: async (body) => { await engine.pair(body.address, body.code); return { ok: true, ...engine.summary() }; },
    forget: () => engine.forget(),
    import: (body) => engine.importProfile(body.profile),
    'load-layout': () => engine.loadNewLayout(),
  };

  const server = http.createServer(async (request, response) => {
    const send = (status, body, type = 'application/json') => {
      response.writeHead(status, {
        'Content-Type': `${type}; charset=utf-8`, 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff',
        'Content-Security-Policy': "default-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors http://127.0.0.1 http://localhost",
      });
      response.end(body);
    };
    try {
      const own = ours(request, server.address().port);
      const { pathname, searchParams } = new URL(request.url, 'http://127.0.0.1');
      if (request.method === 'GET') {
        if (FILES[pathname]) {
          const [name, type] = FILES[pathname];
          return send(200, fs.readFileSync(path.join(PUBLIC, name)), type);
        }
        if (pathname === '/api/state') return send(200, JSON.stringify(engine.summary()));
        if (pathname === '/api/events' && own) return listen(request, response, String(searchParams.get('client')));
        throw new Refused(404, 'Not here');
      }
      const work = request.method === 'POST' && pathname.startsWith('/api/') && Object.hasOwn(posts, pathname.slice(5)) && posts[pathname.slice(5)];
      if (!work) throw new Refused(404, 'Not here');
      const answer = await work(await readBody(request));
      return send(200, JSON.stringify(answer ?? { ok: true }));
    } catch (error) {
      return send(error.status ?? 400, JSON.stringify({ ok: false, error: error.message }));
    }
  });

  function listen(request, response, client) {
    response.writeHead(200, { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-store' });
    pages.get(client)?.end();
    pages.set(client, response);
    tell(response, 'state', JSON.stringify(engine.snapshot()));
    request.on('close', () => {
      if (pages.get(client) !== response) return;
      pages.delete(client);
      // The page went (reloaded, crashed, closed): nothing stays held, and
      // whatever comes back has to be unlocked.
      engine.letGo((held) => held.client === client);
      if (!pages.size) engine.lock('the page closed');
    });
  }

  await new Promise((resolve, reject) => { server.once('error', reject); server.listen(port, '127.0.0.1', resolve); });
  engine.start();
  return {
    server, engine, port: server.address().port,
    async stop() {
      clearInterval(ping);
      await engine.stop();
      for (const response of pages.values()) response.end();
      await new Promise((resolve) => { server.close(resolve); server.closeAllConnections(); });
    },
  };
}

/** Only this Pi's own pages: the Host header stops another website reaching
 * the service by pointing its own name at 127.0.0.1, and the Origin one
 * posting to it. The dashboard's own server sends no Origin. */
function ours(request, port) {
  const names = [`127.0.0.1:${port}`, `localhost:${port}`];
  if (!names.includes(request.headers.host)) throw new Refused(403, 'Only from this Pi');
  const { origin } = request.headers;
  if (origin && !names.some((n) => origin === `http://${n}`)) throw new Refused(403, 'Only from its own page');
  if (['cross-site', 'same-site'].includes(request.headers['sec-fetch-site']) && request.url.startsWith('/api/')) throw new Refused(403, 'Only from its own page');
  return true;
}

async function readBody(request) {
  if (!/^application\/json\b/i.test(request.headers['content-type'] ?? '')) throw new Refused(415, 'JSON only');
  const chunks = [];
  let size = 0;
  for await (const chunk of request) {
    size += chunk.length;
    if (size > MAX_BODY) throw new Refused(413, 'Too big');
    chunks.push(chunk);
  }
  const body = JSON.parse(Buffer.concat(chunks).toString('utf8') || '{}');
  if (!body || typeof body !== 'object' || Array.isArray(body)) throw new Refused(400, 'JSON object only');
  return body;
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const folder = process.env.STATE_DIRECTORY ?? path.join(process.env.HOME ?? '.', '.titandeck-pi');
  const service = await start({ port: Number(process.env.PORT) || 4440, folder });
  console.log(`TitanDeck for the cart: http://127.0.0.1:${service.port}/`);
  let stopping = false;
  for (const signal of ['SIGTERM', 'SIGINT']) process.on(signal, async () => {
    if (stopping) return;
    stopping = true;
    await service.stop();   // puts back anything held at 0% first
    process.exit(0);
  });
}
