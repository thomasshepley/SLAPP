// A Host and a Titan that only answer what a test tells them to.
import { Engine } from '../src/engine.js';

export const until = async (ready, ms = 3000) => {
  const end = Date.now() + ms;
  while (!ready()) {
    if (Date.now() > end) throw new Error(`Still waiting for ${ready}`);
    await new Promise((resolve) => { setTimeout(resolve, 5); });
  }
};
export const pause = (ms) => new Promise((resolve) => { setTimeout(resolve, ms); });

export function memoryStore(files = {}) {
  return { files, read: (name) => files[name] ?? null, write(name, value) { files[name] = structuredClone(value); }, remove(name) { delete files[name]; } };
}

/** An engine that's paired, linked and unlocked, with its loops not running. */
export function engine({ files, type } = {}) {
  const typed = [], sent = [];
  const host = {
    at: { name: 'pc' }, set() {},
    async typeOnDesk(line) { await type?.(line); typed.push(line.join(' ')); return { confirmed: true }; },
    expectLevel: async () => {}, clearSelection: async () => { sent.push('clear desk selection'); return { ok: true }; },
    groupFixtures: async () => ({ ok: true, fixtures: [1, 2, 3] }),
  };
  const titan = {
    handles: async () => [], perform: async (action) => { sent.push(action); return { ok: true }; },
    clearSelection: async () => { sent.push('clear selection'); return { ok: true }; },
    clearProgrammers: async () => { sent.push('clear programmers'); return { ok: true }; },
    selectFixtures: async () => ({ ok: true }), colourTemperature: async () => ({ ok: true }),
  };
  const made = new Engine({ store: memoryStore({ pairing: { address: 'pc', token: 't' }, ...files }), host, titan });
  Object.assign(made.link, { host: true, titan: true, checked: true });
  made.deck.setViews(2);
  made.unlock();
  let id = 0;
  const find = (view, type, test = () => true) => {
    const v = made.deck.views[view];
    const key = made.deck.keysFor(v).find((k) => (k.action?.choice ?? k.action?.type) === type && test(k.action));
    return { view, tag: made.deck.tag(v, key) };
  };
  const press = (view, type, test, more) => {
    const name = `press ${++id}`;
    return { id: name, ...made.press({ id: name, client: 'page', ...find(view, type, test), ...more }) };
  };
  const tap = (...wanted) => { const answer = press(...wanted); made.release(answer.id); return answer; };
  const line = (text) => {
    for (const c of text) {
      if (c === '@') tap(0, 'keypadAt');
      else if (c === '>') made.facts.line += '>';
      else tap(0, 'keypadDigit', (a) => a.value === Number(c));
    }
    tap(0, 'keypadEnter');
  };
  return { engine: made, host, titan, typed, sent, press, tap, line, find };
}
