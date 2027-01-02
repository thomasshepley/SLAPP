import assert from 'node:assert/strict';
import test from 'node:test';
import { HostError } from '../src/host.js';
import { encodeProfile } from '../src/engine.js';
import { defaultProfile } from '../src/profile.js';
import { engine, pause, until } from './helpers.js';

const select = async (made, text = '101') => { made.line(text); await until(() => made.engine.facts.selected.length); await pause(5); };

test('locked: no key does anything', () => {
  const made = engine();
  made.engine.lock('test');
  assert.equal(made.tap(0, 'keypadDigit').ok, false);
  assert.equal(made.engine.facts.line, '');
});

test('it starts locked, and locks itself when left alone', () => {
  const { engine: made } = engine();
  made.touched = Date.now() - 4 * 60_000;
  made.tidy();
  assert.equal(made.locked, false);
  made.touched = Date.now() - 6 * 60_000;
  made.tidy();
  assert.equal(made.locked, true);
});

test('a line goes whole on Enter, and the level is known after it', async () => {
  const made = engine();
  made.line('101@50');
  await until(() => made.typed.length === 1);
  assert.deepEqual(made.typed, ['1 0 1 @ 5 0 enter']);
  await pause(5);
  made.tap(1, 'adjustIntensity', (a) => a.percent === 10);
  await until(() => made.typed.length === 2);
  assert.equal(made.typed[1], '@ 6 0 enter');
});

test('a refused line says so and puts the selection back', async () => {
  const made = engine({ type: () => { throw new HostError('Titan is not in front', { status: 409 }); } });
  made.line('101');
  assert.deepEqual(made.engine.facts.selected, [101]);
  await until(() => made.engine.problem);
  assert.match(made.engine.problem, /not in front/i);
  assert.deepEqual(made.engine.facts.selected, []);
});

test('no nudge and no 0% without a known level', async () => {
  const made = engine();
  await select(made);
  for (const key of ['adjustIntensity', 'flashSelection']) {
    made.engine.problem = null;
    made.tap(1, key);
    await until(() => made.engine.problem);
    assert.match(made.engine.problem, /Level not known/);
  }
  assert.equal(made.typed.length, 1);
});

test('link down: keys are refused, and nothing goes late when it comes back', async () => {
  const made = engine();
  await select(made, '101@50');
  Object.assign(made.engine.link, { host: false, titan: false });
  made.tap(1, 'adjustIntensity');
  await until(() => made.engine.problem);
  Object.assign(made.engine.link, { host: true, titan: true });
  await pause(50);
  assert.equal(made.typed.length, 1);
});

test('one missed answer is not a dropped link; two are', async () => {
  const { engine: made, host, titan } = engine();
  host.hello = async () => ({ paired: true });
  titan.heartbeat = async () => true;
  await made.checkLink();
  assert.equal(made.linkState().state, 'ok');
  host.hello = async () => { throw new HostError('no'); };
  await made.checkLink();
  assert.equal(made.linkState().state, 'ok');
  await made.checkLink();
  assert.equal(made.linkState().state, 'partial');
  titan.heartbeat = async () => false;
  await made.checkLink();
  await made.checkLink();
  assert.equal(made.linkState().state, 'down');
});

test('hold for 0% goes down, and back when let go', async () => {
  const made = engine();
  await select(made, '101@70');
  const held = made.press(1, 'flashSelection');
  await until(() => made.typed.length === 2);
  made.engine.release(held.id);
  await made.engine.flashDone;
  assert.deepEqual(made.typed.slice(1), ['@ 0 enter', '@ 7 0 enter']);
});

for (const [how, go] of [
  ['the page goes quiet', (e) => { for (const h of e.down.values()) h.seen = 0; e.tidy(); }],
  ['it locks', (e) => e.lock('test')],
  ['the service stops', (e) => e.stop()],
]) {
  test(`held at 0%: put back when ${how}`, async () => {
    const made = engine();
    await select(made, '101@70');
    made.press(1, 'flashSelection');
    await until(() => made.typed.length === 2);
    await go(made.engine);
    await made.engine.flashDone;
    assert.equal(made.typed.at(-1), '@ 7 0 enter');
  });
}

test('putting a light back is tried again until it works, with an alarm meanwhile', async () => {
  let broken = false;
  const made = engine({ type: () => { if (broken) throw new HostError('no answer', { unsure: true }); } });
  await select(made, '101@70');
  const held = made.press(1, 'flashSelection');
  await until(() => made.typed.length === 2);
  broken = true;
  made.engine.release(held.id);
  await until(() => made.engine.alarm);
  broken = false;
  await made.engine.flashDone;
  assert.equal(made.typed.at(-1), '@ 7 0 enter');
  assert.equal(made.engine.alarm, null);
});

test('selection moved while held: the lights that went down are the ones put back', async () => {
  const made = engine();
  await select(made, '101@70');
  const held = made.press(1, 'flashSelection');
  await until(() => made.typed.length === 2);
  made.engine.select([5]);
  made.engine.release(held.id);
  await made.engine.flashDone;
  assert.deepEqual(made.typed.slice(2), ['1 0 1 @ 7 0 enter', '5 enter']);
  assert.equal(made.engine.alarm, null);
});

test('lights at different levels each go back to, and nudge from, their own', async () => {
  const made = engine();
  made.engine.select([1, 2, 3]);
  made.engine.level.wasSet(new Map([[1, 0.3], [2, 0.8], [3, 0.3]]));
  const held = made.press(1, 'flashSelection');
  await until(() => made.typed.length === 1);
  made.engine.release(held.id);
  await made.engine.flashDone;
  assert.deepEqual(made.typed, ['@ 0 enter', '1 and 3 @ 3 0 enter', '2 @ 8 0 enter', '1 thro 3 enter']);
  made.typed.length = 0;
  made.tap(1, 'adjustIntensity', (a) => a.percent === 10);
  await until(() => made.typed.length === 3);
  assert.deepEqual(made.typed, ['1 and 3 @ 4 0 enter', '2 @ 9 0 enter', '1 thro 3 enter']);
});

test('a nudge straight after a typed level works from that level', async () => {
  const made = engine({ type: () => pause(20) });
  await select(made, '101@50');
  await until(() => made.typed.length === 1);
  made.line('@80');
  made.tap(1, 'adjustIntensity', (a) => a.percent === 10);
  await until(() => made.typed.length === 3);
  assert.deepEqual(made.typed.slice(1), ['@ 8 0 enter', '@ 9 0 enter']);
});

test("a refused level doesn't count, nor does a nudge worked out from it", async () => {
  let refuse = false;
  const made = engine({ type: async () => { await pause(10); if (refuse) throw new HostError('no', { status: 409 }); } });
  await select(made, '101@50');
  await until(() => made.typed.length === 1);
  await pause(5);
  refuse = true;
  made.line('@80');
  made.tap(1, 'adjustIntensity', (a) => a.percent === 10);
  await until(() => /didn't go in/.test(made.engine.problem ?? ''));
  refuse = false;
  made.tap(1, 'adjustIntensity', (a) => a.percent === 10);
  await until(() => made.typed.length === 2);
  assert.equal(made.typed[1], '@ 6 0 enter');
});

test('CLEAR waits for the line before it', async () => {
  const order = [];
  const made = engine({ type: async () => { await pause(20); order.push('typed'); } });
  made.titan.clearSelection = async () => { order.push('cleared'); return { ok: true }; };
  made.line('101');
  made.tap(0, 'keypadClear');
  await until(() => order.length === 2);
  assert.deepEqual(order, ['typed', 'cleared']);
});

test("a CLEAR that didn't work never goes on to the programmers", async () => {
  const made = engine();
  await select(made);
  made.titan.clearSelection = async () => ({ ok: false, error: 'no' });
  made.tap(0, 'keypadClear');
  await until(() => made.engine.problem);
  made.tap(0, 'keypadClear', undefined, { sure: true });
  await pause(20);
  assert.ok(!made.sent.includes('clear programmers'));
});

test('a level goes with the fixtures it is for', async () => {
  const made = engine();
  const asked = [];
  made.host.typeOnDesk = async (line, selected) => { asked.push(selected); return { confirmed: true }; };
  await select(made, '101@50');
  made.tap(1, 'adjustIntensity');
  await until(() => asked.length === 2);
  assert.deepEqual(asked, [null, [101]]);
});

test('a 0% the desk refused needs no putting back', async () => {
  let refuse = false;
  const made = engine({ type: () => { if (refuse) throw new HostError('not in front', { status: 409 }); } });
  await select(made, '101@70');
  refuse = true;
  const held = made.press(1, 'flashSelection');
  await until(() => made.engine.problem);
  made.engine.release(held.id);
  await made.engine.flashDone;
  assert.equal(made.engine.alarm, null);
  assert.equal(made.engine.flash, null);
});

test('CLEAR: the selection, then every programmer only when held', async () => {
  const made = engine();
  await select(made);
  made.tap(0, 'keypadClear');
  await until(() => !made.engine.facts.selected.length);
  assert.deepEqual(made.sent, ['clear selection']);
  assert.equal(made.tap(0, 'keypadClear').ok, false);
  made.tap(0, 'keypadClear', undefined, { sure: true });
  await until(() => made.sent.includes('clear programmers'));
});

test('a key that changed under the finger does nothing', async () => {
  const made = engine();
  const old = made.find(0, 'keypadDigit');
  made.engine.deck.show(made.engine.deck.views[0], 'menu');
  assert.equal(made.engine.press({ id: 'x', client: 'page', ...old }).ok, false);
});

test('let go before the press arrived: it does nothing', () => {
  const made = engine();
  made.engine.release('early');
  assert.equal(made.engine.press({ id: 'early', client: 'page', ...made.find(0, 'keypadDigit') }).ok, false);
  assert.equal(made.engine.down.size, 0);
});

test('GO fires, then releases, and never guesses', async () => {
  const profile = encodeProfile({ ...defaultProfile(), cueSlots: [{ slot: 0, cue: { titanId: 9, page: 0, index: 0, legend: 'Wash' } }] });
  const made = engine({ files: { layout: { deck: { profile }, from: 'iPad', revision: 'a' } } });
  made.engine.deck.showPage(made.engine.deck.views[0], 3);
  made.titan.handles = async () => null;
  made.tap(0, 'cueGo');
  await until(() => made.engine.problem);
  assert.equal(made.sent.length, 0);
  made.titan.handles = async () => [{ titanId: 9, active: false, legend: 'Wash', page: 0, index: 0 }];
  made.tap(0, 'cueGo');
  await until(() => made.sent.length === 1);
  await pause(5);
  made.tap(0, 'cueGo');
  await until(() => made.sent.length === 2);
  assert.deepEqual(made.sent.map((s) => s.type), ['fireHandle', 'releaseHandle']);
});

test("the iPad's keys load by themselves once, then wait to be asked", async () => {
  const made = engine();
  const share = (revision, name) => { made.host.sharedDeck = async () => ({ revision, sharedBy: 'iPad', deck: { profile: { ...encodeProfile(defaultProfile()), name } } }); };
  share('a', 'First');
  await made.engine.readSharedLayout();
  assert.equal(made.engine.deck.profile.name, 'First');
  share('b', 'Second');
  await made.engine.readSharedLayout();
  assert.equal(made.engine.deck.profile.name, 'First');
  assert.equal(made.engine.newLayout.from, 'iPad');
  made.engine.loadNewLayout();
  assert.equal(made.engine.deck.profile.name, 'Second');
  assert.equal(made.engine.store.files.layout.revision, 'b');
});

test('the token never leaves the service', () => {
  const { engine: made } = engine({ files: { pairing: { address: 'pc', token: 'SECRET' } } });
  assert.ok(!JSON.stringify([made.snapshot(), made.summary()]).includes('SECRET'));
});
