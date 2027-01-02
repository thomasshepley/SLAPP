import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { start } from '../server.js';
import { Echoes } from '../src/echoes.js';
import { readAddress } from '../src/host.js';
import { Level } from '../src/level.js';
import { Store } from '../src/store.js';
import { actionPath, findPalette, parseHandles, parseLevel } from '../src/titan.js';
import { Typing } from '../src/typing.js';

test('lines are typed in order, quick nudges as one, stale ones never', async () => {
  let now = 0;
  const typed = [], gates = [];
  const typing = new Typing((line) => { typed.push(line[0]); return new Promise((resolve) => { gates.push(resolve); }); }, { now: () => now });
  const first = typing.add(['a']);
  const replaced = typing.add(['b'], { level: [1] });
  const kept = typing.add(['c'], { level: [1] });
  const other = typing.add(['d'], { level: [2] });   // other fixtures: not the same nudge
  gates.shift()(); await first;
  gates.shift()(); await kept;
  assert.equal((await replaced).replaced, true);
  const late = typing.add(['e']), back = typing.add(['f'], { must: true });
  now = 5000;
  gates.shift()(); await other;
  assert.equal((await late).ok, false);
  gates.shift()();
  assert.equal((await back).ok, true);
  assert.deepEqual(typed, ['a', 'c', 'd', 'f']);
});

test("a live reading that doesn't follow the deck isn't trusted", () => {
  let now = 0;
  const level = new Level(() => now);
  level.wasSet(new Map([[1, 0.5]]));
  now = 3500;
  level.read(1, 0.2);
  assert.deepEqual(level.of(1), { level: 0.5, live: false });
  level.read(1, 0.5);
  assert.deepEqual(level.of(1), { level: 0.5, live: true });
  assert.equal(level.current([2]).levels, null);
});

test('levels that differ are kept apart, and a gap among them is not guessed', () => {
  const level = new Level();
  level.wasSet(new Map([[1, 0.3], [2, 0.8]]));
  assert.deepEqual([...level.current([1, 2]).levels], [[1, 0.3], [2, 0.8]]);
  assert.equal(level.current([1, 2, 3]).levels, null);
  assert.deepEqual([...level.current([1, 3]).levels], [[1, 0.3], [3, 0.3]]);
});

test("our own selections coming back late aren't the desk changing its mind", () => {
  let now = 0;
  const echoes = new Echoes(() => now);
  const first = echoes.expect([101]), second = echoes.expect([102]);
  first.landed(); second.landed();
  assert.equal(echoes.isStale([101]), true);
  assert.equal(echoes.isStale([102]), false);
  assert.equal(echoes.isStale([7]), false);
  now = 4000;   // settled: if it still says 101, it means it
  assert.equal(echoes.isStale([101]), false);
});

test("Titan's answers, in the shapes it gives them", () => {
  const [handle] = parseHandles('[{"titanId":"7","userNumber":{"hashCode":12},"Active":true,"Legend":"Wash","handleLocation":{"page":1,"index":2},"properties":[{"Key":"FaderLevel","Value":"50%"}]}]');
  assert.deepEqual([handle.titanId, handle.userNumber, handle.active, handle.legend, handle.page, handle.index, handle.level], [7, 12, true, 'Wash', 1, 2, 0.5]);
  assert.equal(parseHandles('<html>'), null);
  assert.equal(parseLevel('{"Level":0.8}'), 0.8);
  const palettes = [{ legend: '13200K' }, { legend: 'Tungsten 3200 K' }, { legend: '3200' }];
  assert.equal(findPalette(palettes, 3200), palettes[1]);
  assert.equal(findPalette(palettes, 5600), null);
});

test('a raw key can only reach /titan/script/2/', () => {
  assert.equal(actionPath({ type: 'raw', path: '/Macros/Run?macroId=Some Name' }), 'Macros/Run?macroId=Some%20Name');
  for (const path of ['../../x', 'a/%2E%2e/b', 'a\\b', '']) assert.equal(actionPath({ type: 'raw', path }), null);
  assert.equal(actionPath({ type: 'somethingNew' }), null);
});

test('addresses', () => {
  assert.deepEqual(readAddress(' 192.168.1.20 '), { name: '192.168.1.20', port: 4431 });
  assert.deepEqual(readAddress('titan-pc.local:5000'), { name: 'titan-pc.local', port: 5000 });
  for (const bad of ['', 'http://pc', 'pc/x', 'a@b', 'pc:0', 'pc:99999']) assert.equal(readAddress(bad), null);
});

test('the service: its files, its own pages only, and the lock when the page goes', async (t) => {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), 'titandeck-pi-'));
  new Store(folder).write('pairing', { address: '127.0.0.1:1', token: 't' });
  assert.equal(fs.statSync(path.join(folder, 'pairing.json')).mode & 0o777, 0o600);
  const service = await start({ port: 0, folder, titanPorts: { viaHost: 1, direct: 1 }, log: () => {} });
  t.after(async () => { await service.stop(); fs.rmSync(folder, { recursive: true }); });
  const at = `http://127.0.0.1:${service.port}`;
  const post = (what, { headers = {}, body = '{}' } = {}) => fetch(`${at}/api/${what}`, { method: 'POST', body, headers: { 'Content-Type': 'application/json', ...headers } });

  const page = await fetch(at);
  assert.equal(page.status, 200);
  assert.match(page.headers.get('content-security-policy'), /frame-ancestors http:\/\/127\.0\.0\.1 http:\/\/localhost/);
  assert.deepEqual(Object.keys(await (await fetch(`${at}/api/state`)).json()), ['type', 'link', 'locked', 'text']);

  assert.equal((await post('unlock', { headers: { Origin: 'http://example.com' } })).status, 403);
  assert.equal((await post('unlock', { headers: { 'Content-Type': 'text/plain' } })).status, 415);
  assert.equal((await post('constructor')).status, 404);
  assert.equal((await post('pair', { body: JSON.stringify({ address: 'x y', code: '123456' }) })).status, 400);
  assert.equal((await fetch(`${at}/../server.js`)).status, 404);

  const open = new AbortController();
  const events = await fetch(`${at}/api/events?client=me`, { signal: open.signal });
  assert.match(new TextDecoder().decode((await events.body.getReader().read()).value), /^event: state/);
  await post('unlock', { headers: { Origin: at } });
  assert.equal(service.engine.locked, false);
  open.abort();
  while (!service.engine.locked) await new Promise((resolve) => { setTimeout(resolve, 10); });
});
