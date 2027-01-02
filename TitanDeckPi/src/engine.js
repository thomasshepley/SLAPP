// What TitanDeck does between a key and the desk (App/AppState.swift), for a
// screen that's always there and easily leant on. Everything lives here: the
// page only draws what it's given and sends presses back, so a page that
// reloads, freezes or vanishes can't leave a light held at 0%.
import { EventEmitter } from 'node:events';
import { Deck } from './deck.js';
import { Echoes } from './echoes.js';
import { readAddress } from './host.js';
import * as keys from './keys.js';
import { Level } from './level.js';
import { MASTER_FADERS, MASTERS_PAGE, readGroupSets, setTitanPage } from './pages.js';
import { defaultProfile, geometry, readProfile } from './profile.js';
import { legendKelvin } from './titan.js';
import { Typing } from './typing.js';

export const LOCK_CHOICES = [1, 5, 15, 60];   // minutes without a touch
const HELD_FOR = 2000;        // a held key the page has gone quiet about is let go
const MENU_HOLD = 1000;
const CLEAR_HOLD = 600;       // the page holds for this long before it sends it
const SHOW_RESULT = 1200;
const CUES_FRESH = 2500;
const RESTORE_TRIES = 60_000;
/** Not while something's held at 0%: they'd change what it's put back on. */
const MOVES_FLASH = new Set(['keypadEnter', 'keypadExit', 'keypadClear', 'adjustIntensity', 'flashSelection',
  'nextFixture', 'previousFixture', 'allFixtures', 'pickGroup']);

const sleep = (ms) => new Promise((resolve) => { setTimeout(resolve, ms); });
const same = (a, b) => a.length === b.length && a.every((n, i) => n === b[i]);
const sameSet = (a, b) => same([...a].sort((x, y) => x - y), [...b].sort((x, y) => x - y));

export class Engine extends EventEmitter {
  constructor({ store, host, titan, log = () => {} }) {
    super();
    Object.assign(this, { store, host, titan, log });
    this.pairing = store.read('pairing');
    host.set(this.pairing);
    titan.address = host.at?.name ?? null;
    this.settings = { lockAfter: 5, ...store.read('settings') };
    this.link = { host: false, titan: false, paired: true, misses: { host: 2, titan: 2 }, checked: false };
    this.locked = true;
    this.touched = Date.now();
    this.problem = null;      // what last went wrong with a key
    this.alarm = null;        // lights that may have been left at 0%
    this.down = new Map();    // press id -> what's held
    this.gone = new Set();    // presses let go of before they arrived
    this.results = new Map(); // spot -> {ok, until}
    this.latched = new Set();
    this.flash = null;
    this.level = new Level();
    this.typing = new Typing(async (line, selected) => {
      const answer = await host.typeOnDesk(line, selected);
      // A Host before 0.19 says it's queued them, which isn't the same thing.
      if (answer?.confirmed !== true) throw new Error('TitanDeck Host on the PC is too old to confirm what it types: update it (0.19 or later)');
    });
    this.citp = { linked: false, fixtures: null, followed: null, confirms: false };
    this.echoes = new Echoes();
    this.rig = { list: [], index: null };
    this.newLayout = null;
    this.loops = [];
    this.facts = {
      selected: [], line: '', level: null, kelvin: null, highlight: false, heldColour: '#FFB300',
      active: new Set(), activeNumbers: new Set(), cues: [], cuesAt: 0, workspaces: new Map(),
      masters: null, groups: new Map(), groupNumbers: new Map(), groupSets: readGroupSets(null),
      opened: (overlay) => this.opened(overlay), saveLayout: () => this.saveLayout(),
    };
    this.fadeRules = [];
    this.layout = { revision: null, from: null };
    let profile = defaultProfile();
    const saved = store.read('layout');
    if (saved) {
      try {
        profile = this.takeLayout(saved);
        this.layout = { revision: saved.revision ?? null, from: saved.from ?? null };
      } catch (error) { log(`The saved layout can't be used (${error.message}): back to the default`); }
    }
    this.deck = new Deck(profile, this.facts);
  }

  // --- Running ---

  start() {
    this.every(1000, () => this.checkLink());
    this.every(300, () => this.followSelection());
    this.every(400, () => this.readLevel());
    this.every(1000, () => this.readCues());
    this.every(15000, () => this.readWorkspaces());
    this.every(10000, () => this.readSharedLayout());
    this.every(250, () => this.tidy());
  }

  /** Runs `work` again `ms` after it last finished. */
  every(ms, work) {
    const loop = { timer: null };
    this.loops.push(loop);
    const run = async () => {
      try { await work(); } catch (error) { this.log(error.message); }
      if (!this.stopped) loop.timer = setTimeout(run, ms);
    };
    run();
  }

  /** Puts back anything held, then stops. */
  async stop() {
    this.letGo(() => true);
    await Promise.race([this.flashDone, sleep(8000)]);
    this.stopped = true;
    for (const loop of this.loops) clearTimeout(loop.timer);
  }

  changed() {
    if (this.telling) return;
    this.telling = setImmediate(() => { this.telling = null; this.emit('changed'); });
  }

  // --- The link ---

  async checkLink() {
    if (!this.pairing) { this.link.checked = true; return; }
    const { pairing } = this;
    const asked = this.host.hello().catch(() => null);
    const [hello, titan] = await Promise.all([asked, this.titan.heartbeat(asked)]);
    if (pairing !== this.pairing) return;
    const before = this.linkState().state;
    // Two misses in a row is a dropped link; one is a busy network.
    const mark = (name, ok) => {
      this.link.misses[name] = ok ? 0 : this.link.misses[name] + 1;
      this.link[name] = this.link.misses[name] < 2;
    };
    mark('host', hello != null);
    mark('titan', titan);
    if (hello) this.link.paired = hello.paired === true;
    this.link.checked = true;
    if (!this.link.host) Object.assign(this.citp, { linked: false, fixtures: null, followed: null });
    const { state, text } = this.linkState();
    if (state !== before) this.log(`Link: ${text}`);
    this.changed();
  }

  linkState() {
    const { link } = this;
    if (!this.pairing) return { state: 'unpaired', text: 'Not paired with TitanDeck Host yet' };
    if (!link.paired) return { state: 'unpaired', text: "The Titan PC doesn't know this Pi any more: pair it again" };
    if (!link.checked) return { state: 'down', text: 'Looking for Titan...' };
    if (link.host && link.titan) return { state: 'ok', text: 'Linked to Titan' };
    if (link.titan) return { state: 'partial', text: "TitanDeck Host isn't answering: cues work, the keypad and levels don't" };
    return { state: 'down', text: link.host ? "Titan isn't answering (TitanDeck Host is)" : 'No link to the Titan PC' };
  }

  /** Throws why a key can't reach the desk now. */
  need(what) {
    const { state, text } = this.linkState();
    if (state === 'unpaired' || state === 'down' || (what === 'host' && state !== 'ok')) throw new Error(`Not sent. ${text}`);
  }

  async pair(address, code) {
    const at = readAddress(address);
    if (!at) throw new Error("That isn't an address. Type the Titan PC's, like 192.168.1.20.");
    if (!/^\d{6}$/.test(String(code).trim())) throw new Error('The code is the 6 digits in the TitanDeck Host window.');
    if (this.flash) throw new Error('Let go of the 0% key first.');
    const asking = Object.assign(Object.create(Object.getPrototypeOf(this.host)), { at, token: null });
    const answer = await asking.pair(String(code).trim(), 'Cart (Raspberry Pi)');
    if (!answer?.token) throw new Error("That PC answered, but not like TitanDeck Host.");
    this.pairing = { address: String(address).trim(), token: answer.token, hostName: answer.hostName ?? '' };
    this.store.write('pairing', this.pairing);
    this.usePairing();
    await this.checkLink();
  }

  forget() {
    if (this.flash) throw new Error('Let go of the 0% key first.');
    this.pairing = null;
    this.store.remove('pairing');
    this.usePairing();
  }

  usePairing() {
    this.host.set(this.pairing);
    this.titan.address = this.host.at?.name ?? null;
    Object.assign(this.link, { paired: true, host: false, titan: false, misses: { host: 2, titan: 2 }, checked: false });
    this.citp = { linked: false, fixtures: null, followed: null, confirms: false };
    Object.assign(this.facts, { line: '', cues: [], cuesAt: 0, active: new Set(), activeNumbers: new Set(), masters: null });
    this.facts.groups.clear();
    this.facts.workspaces.clear();
    this.level.forget();
    this.select([]);
    this.lock('Pairing changed');
  }

  // --- The lock ---

  unlock() {
    this.locked = false;
    this.touched = Date.now();
    this.changed();
  }

  lock(why) {
    this.letGo(() => true);
    if (!this.locked) this.log(`Locked: ${why}`);
    this.locked = true;
    this.changed();
  }

  set(settings) {
    if (LOCK_CHOICES.includes(settings.lockAfter)) this.settings.lockAfter = settings.lockAfter;
    this.store.write('settings', this.settings);
    this.changed();
  }

  /** Quarter-second housekeeping: held keys, results that have been seen, the lock. */
  tidy() {
    const now = Date.now();
    this.letGo((held) => now - held.seen > HELD_FOR);
    for (const [key, result] of this.results) if (now > result.until) { this.results.delete(key); this.changed(); }
    if (!this.locked && !this.down.size && now - this.touched > this.settings.lockAfter * 60_000) this.lock('not touched for a while');
    const { level, live } = this.level.current(this.facts.selected);
    if (level !== this.facts.level || live !== this.facts.live) { Object.assign(this.facts, { level, live }); this.changed(); }
  }

  // --- Presses ---

  /** A key went down. `id` is the page's own name for the press. Returns
   * {ok, error}; what the desk made of it shows on the key later. */
  press({ id, view: number, tag, client, sure }) {
    if (this.gone.delete(id)) return { ok: false, error: 'Already let go' };
    if (this.locked) return { ok: false, error: 'Locked' };
    const view = this.deck.views[number];
    const key = view && this.deck.keysFor(view).find((k) => this.deck.tag(view, k) === tag);
    if (!key) return { ok: false, error: 'That key had just changed' };
    if (!key.action) return { ok: true };
    if (key.action.type === 'keypadClear' && this.deck.clearStep() === 'programmers' && sure !== true) {
      return { ok: false, error: 'Hold CLEAR to clear every programmer' };
    }
    this.touched = Date.now();
    const held = { id, client, view, key, spot: this.spot(number, key), seen: Date.now() };
    this.down.set(id, held);
    if (key.pressedStyle?.mode === 'latch' && !this.latched.delete(key.id)) this.latched.add(key.id);
    const { action } = key;
    if (action.type === 'mainMenu') {
      held.menu = setTimeout(() => { held.menu = null; this.deck.show(view, 'menu'); this.changed(); }, MENU_HOLD);
    } else if (action.type === 'openSettings') {
      this.emit('openSettings', client);
    } else if (this.deck.local(view, action)) {
      this.problem = null;
    } else {
      this.run(held).then(() => this.report(held, null), (error) => this.report(held, error.message));
    }
    this.changed();
    return { ok: true };
  }

  release(id) {
    const held = this.down.get(id);
    if (!held) {
      // Overtaken on the way here: remembered, so the press does nothing.
      this.gone.add(id);
      if (this.gone.size > 50) this.gone.delete(this.gone.values().next().value);
      return;
    }
    this.down.delete(id);
    if (held.menu) {
      clearTimeout(held.menu);
      this.deck.menuTap(held.view);
    }
    if (this.flash?.press === id) this.endFlash();
    this.changed();
  }

  /** The page is still there with these held. */
  holding(ids) {
    for (const id of ids) if (this.down.has(id)) this.down.get(id).seen = Date.now();
  }

  /** Lets go of every held key that `which` picks, without tapping Menu. */
  letGo(which) {
    for (const held of [...this.down.values()].filter(which)) {
      clearTimeout(held.menu);
      held.menu = null;
      this.release(held.id);
    }
  }

  /** A key's place on a deck, for as long as that page is up. */
  spot(number, key) { return `${number}:${this.deck.views[number].turn}:${key.index}`; }

  report(held, error) {
    this.results.set(held.spot, { ok: !error, until: Date.now() + SHOW_RESULT });
    if (error) {
      this.problem = error;
      this.log(`Key "${held.key.label.replaceAll('\n', ' ')}": ${error}`);
    } else this.problem = null;
    this.changed();
  }

  /** Does a key that reaches the desk. Throws what went wrong. */
  async run({ id, view, key: { action } }) {
    const titan = async (wanted) => {
      this.need('titan');
      const answer = await this.titan.perform(wanted);
      if (!answer.ok) throw new Error(answer.error);
    };
    if (this.flash && MOVES_FLASH.has(action.choice ?? action.type)) throw new Error('Let go of the 0% key first');
    switch (action.type) {
      case 'keypadDigit': case 'keypadAt': case 'keypadThro': return this.typeOnLine(action);
      case 'keypadEnter': return this.enter(view);
      case 'keypadExit':
        if (this.facts.line) { this.facts.line = ''; return undefined; }
        return this.typeLine(['exit']);
      case 'keypadClear': return this.clear();
      case 'adjustIntensity': return this.nudge(action.percent);
      case 'flashSelection': return this.startFlash(id);
      case 'cueGo': {
        const cue = this.deck.profile.cueSlots.find((s) => s.slot === action.slot)?.cue;
        if (!cue) throw new Error('No cue on this key yet: put one on with Connect Cue');
        return this.latchGo(cue.titanId);
      }
      case 'cueFade': throw new Error('No cue on this key yet: put one on with Connect Cue');
      case 'colourTemperature': return this.colour(action.kelvin);
      case 'toggleHighlight':
        await titan(action);
        this.facts.highlight = !this.facts.highlight;
        return undefined;
      case 'nextFixture': case 'previousFixture': case 'allFixtures': {
        const line = this.citp.linked ? this.rigLine(action.type) : null;
        return line ? this.selectOnDesk(line) : titan(action);
      }
      case 'setGroupMaster': return this.setMaster(action.titanId, action.level);
      case 'choice':
        if (action.choice === 'pickGroup') return this.pickGroup(view, action.titanId);
        if (action.choice === 'masterLevel') {
          const { titanId } = view.overlay;
          this.deck.show(view, 'masters');
          return this.setMaster(titanId, action.level);
        }
        if (action.choice === 'fadeTime') return this.setFade(view, action.seconds);
        throw new Error("This key isn't one the Pi can do");
      default:
        await titan(action);
        return undefined;
    }
  }

  // --- The keypad ---

  typeOnLine({ type, value }) {
    const next = this.facts.line + (type === 'keypadAt' ? '@' : type === 'keypadThro' ? '>' : String(Math.min(Math.max(value, 0), 9)));
    if (next.length > keys.MAX_LINE) throw new Error("That's as long as a line can be");
    this.facts.line = next;
  }

  /** Types one line, or throws why it wasn't typed. */
  async typeLine(line, options) {
    if (!options?.must) this.need('host');
    const result = await this.typing.add(line, options);
    if (!result.ok) throw Object.assign(new Error(result.error), { maybe: result.maybe });
  }

  /** Something that has to wait its turn with the lines, or throws. */
  async inTurn(work, options) {
    const result = await this.typing.add(work, options);
    if (!result.ok) throw Object.assign(new Error(result.error), { maybe: result.maybe });
  }

  /** A long line goes in the pieces the Host takes, Enter last. Only ever
   * from inside a turn, so nothing gets in between them. */
  async typePieces(line) {
    for (let at = 0; at < line.length; at += keys.MAX_DESK_KEYS) {
      try {
        await this.typing.send(line.slice(at, at + keys.MAX_DESK_KEYS));
      } catch (error) {
        // Part of it may be on the desk's command line: back it out.
        if (at > 0) await this.typing.send(['exit']).catch(() => {});
        throw Object.assign(new Error(`Not typed on the desk: ${error.message}`), { unsure: error.unsure });
      }
    }
  }

  /** Selects these on the desk, as one turn. */
  async selectOnDesk(fixtures) {
    this.need('host');
    const echo = this.echoes.expect(fixtures);
    try {
      await this.inTurn(() => this.typePieces(keys.selectingKeys(fixtures)));
      echo.landed();
    } catch (error) { echo.failed(); throw error; }
    return echo;
  }

  /** Lights at different levels, each typed with its fixtures named, then the
   * selection put back. From inside a turn. */
  async typeLevels(lines) {
    const { selected } = this.facts;
    const last = this.echoes.expect(selected);
    try {
      for (const line of lines) {
        const echo = this.echoes.expect(line.fixtures, true);
        try { await this.typePieces(line.keys); } finally { echo.landed(); }
      }
    } finally {
      // Back to what was selected, whether or not they all went.
      try {
        if (selected.length) await this.typePieces(keys.selectingKeys(selected));
        else await this.clearDesk();
      } catch (error) { this.problem = `The selection may not be what it was: ${error.message}`; }
      last.landed();
    }
  }

  async enter(view) {
    const { line, selected: before } = this.facts;
    if (!line) return this.typeLine(['enter']);
    this.need('host');   // the line stays, to send when the link's back
    const typed = keys.lineKeys(line);
    if (!typed || typed.length > keys.MAX_DESK_KEYS) throw new Error('That line is too long to type in one go, so none of it was typed');
    const fixtures = keys.typedFixtures(line), percent = keys.typedLevel(line);
    this.facts.line = '';
    // Shown straight away; if it isn't typed, back to what there was.
    if (fixtures) {
      this.select(fixtures);
      if (!line.includes('@')) this.deck.selectionArrived(view);
    }
    const target = fixtures ?? before;
    if (percent != null && target.length) this.host.expectLevel(target, percent / 100).catch(() => {});
    const echo = fixtures && this.echoes.expect(fixtures);
    // The next key works from this level straight away; a refusal takes it back.
    const levels = percent == null ? null : new Map(target.map((f) => [f, percent / 100]));
    const change = levels && this.level.wasSet(levels);
    try {
      // A level on its own goes with the fixtures it's for.
      await this.typeLine(typed, levels && !fixtures ? { level: before } : undefined);
    } catch (error) {
      echo?.failed();
      change?.refused();
      if (fixtures && same(this.facts.selected, fixtures)) this.select(before);
      throw error;
    }
    echo?.landed();
    if (levels) change.landed();
    else if (line.includes('@')) this.level.forget(target);   // "@ 5" is 5% or 50%, by a Titan setting
    if (fixtures) await this.checkSelected(fixtures, before, echo);
    return undefined;
  }

  /** After a selection is typed, the desk's own (over CITP) should be it. */
  async checkSelected(fixtures, before, echo) {
    if (!this.citp.linked) return;
    for (let i = 0; i < 6; i++) {
      if (!echo.isLatest()) return;
      if (sameSet(this.citp.fixtures ?? [], fixtures)) { this.citp.confirms = true; return; }
      await sleep(250);
    }
    // Something else selected since, or CITP has yet to confirm one: no telling.
    if (!this.citp.linked || !this.citp.confirms || !echo.isLatest() || !same(this.facts.selected, fixtures)) return;
    const has = this.citp.fixtures ?? [];
    // "1 THRU 10" with no fixture 5: the desk has the ones there are.
    const gaps = has.length && has.every((n) => fixtures.includes(n)) && !sameSet(has, before);
    this.select(has);
    if (gaps) return;
    throw new Error(`Typed, but the desk has ${has.length ? keys.selectionText(has) : 'nothing'} selected, not ${keys.selectionText(fixtures)}. Is something else open on the desk?`);
  }

  /** The line, then the selection, then every programmer. It waits its turn:
   * a CLEAR that overtook a line would leave that line's fixtures selected. */
  async clear() {
    const step = this.deck.clearStep();
    if (step === 'line') { this.facts.line = ''; return; }
    this.need('titan');
    await this.inTurn(async () => {
      const before = this.facts.selected;
      const echo = this.echoes.expect([]);
      const problems = [];
      try {
        await this.clearDesk();
        echo.landed();
        if (same(before, this.facts.selected)) this.select([]);
      } catch (error) { echo.failed(); problems.push(error.message); }
      if (step === 'programmers') {
        this.level.forget();
        const cleared = await this.titan.clearProgrammers();
        if (!cleared.ok) problems.push(`Programmers not cleared: ${cleared.error}`);
        this.deck.showPage(this.deck.views[0], this.deck.views[0].home);
      }
      if (problems.length) throw new Error(problems.join('. '));
    });
  }

  /** Over CITP when the Host hears the desk, else every user's by the WebAPI. */
  async clearDesk() {
    const byHost = this.citp.linked ? await this.host.clearSelection().catch(() => null) : null;
    const cleared = byHost ? { ok: byHost.ok, error: byHost.message } : await this.titan.clearSelection(true);
    if (byHost) await this.titan.clearSelection();
    if (!cleared.ok) throw new Error(`Selection not cleared: ${cleared.error}`);
  }

  select(fixtures) {
    if (same(fixtures, this.facts.selected)) return;
    this.facts.selected = fixtures;
    this.facts.kelvin = null;
    this.facts.level = this.level.current(fixtures).level;
    for (const view of this.deck?.views ?? []) view.strip = 0;
    if (!fixtures.length) this.deck?.selectionGone();
    this.changed();
  }

  /** RIG on the desk's own selection: the fixtures to select next. */
  rigLine(type) {
    const { selected } = this.facts, { rig } = this;
    const stepping = rig.index != null && rig.list.length
      && (same(selected, rig.list) || (selected.length <= 1 && selected.every((n) => rig.list.includes(n))));
    if (!stepping) Object.assign(rig, { list: selected, index: null });
    const count = rig.list.length;
    if (!count) return null;
    if (type === 'allFixtures') { rig.index = null; return rig.list; }
    const step = type === 'nextFixture' ? 1 : -1;
    rig.index = rig.index == null ? (step > 0 ? 0 : count - 1) : (rig.index + step + count) % count;
    return [rig.list[rig.index]];
  }

  // --- Levels ---

  /** The selection and every fixture's level, or a refusal: a nudge from a
   * guess, or a 0% that can't be put back, is worse than none. */
  knownLevels() {
    this.need('host');
    const fixtures = this.facts.selected;
    if (!fixtures.length) throw new Error('Nothing selected');
    const { levels, mixed } = this.level.current(fixtures);
    if (!levels) throw new Error(`Level not known yet, so not sent. Set it once from the keypad ("@ 50").${this.level.why ? ` (${this.level.why})` : ''}`);
    return { fixtures, levels, mixed };
  }

  typeLevel(fixtures, percent, options = {}) {
    return this.typeLine(keys.levelKeys(percent), {
      level: fixtures,
      check: () => (same(this.facts.selected, fixtures) ? null : 'Not sent: the selection had just changed'),
      ...options,
    });
  }

  /** Each light from its own level. */
  async nudge(by) {
    const { fixtures, levels, mixed } = this.knownLevels();
    const percents = new Map([...levels].map(([f, level]) => [f, keys.nudged(level * 100, by)]));
    const lines = mixed ? keys.levelLines(percents) : null;
    if (mixed && !lines) throw new Error('These lights are at too many different levels to nudge together, so they were left alone');
    // So the next quick nudge adds to this one; a refusal takes it back.
    const refused = this.level.basis(fixtures);
    const check = () => (!same(this.facts.selected, fixtures) ? 'Not sent: the selection had just changed'
      : refused() ? "Not sent: the level before it didn't go in" : null);
    const change = this.level.wasSet(new Map([...percents].map(([f, percent]) => [f, percent / 100])));
    try {
      if (!mixed) {
        const percent = percents.get(fixtures[0]);
        this.host.expectLevel(fixtures, percent / 100).catch(() => {});
        await this.typeLevel(fixtures, percent, { check });
      } else {
        await this.inTurn(() => this.typeLevels(lines), { check });
      }
      change.landed();
    } catch (error) {
      change.refused();
      throw error;
    }
  }

  /** HOLD FOR 0%: down now, and each light back to its own level on letting go. */
  async startFlash(press) {
    const { fixtures, levels, mixed } = this.knownLevels();
    const back = keys.levelLines(new Map([...levels].map(([f, level]) => [f, Math.round(level * 100)])));
    if (mixed && !back) throw new Error("These lights are at too many different levels to put back quickly after Hold for 0%, so they were left alone. Hold fewer at a time.");
    const seconds = this.fadeRules.find((r) => fixtures[0] >= Math.min(r.from, r.to) && fixtures[0] <= Math.max(r.from, r.to) && r.seconds > 0)?.seconds ?? 0;
    const level = mixed ? null : levels.get(fixtures[0]);
    // Lights at different levels can't be faded with one typed level: straight to 0.
    const flash = { press, fixtures, levels, level, back, seconds: mixed ? 0 : seconds, at: level, sent: false, ending: false };
    this.flash = flash;
    this.flashDone = new Promise((resolve) => { flash.done = resolve; });
    flash.going = this.ramp(flash, 0, () => flash.ending);
    await flash.going;
  }

  /** Steps the level to `to`; one step when there's no fade. */
  async ramp(flash, to, stop) {
    const steps = flash.seconds ? keys.rampSteps(flash.at * 100, to * 100, flash.seconds) : [{ at: 0, percent: to * 100 }];
    const start = Date.now();
    for (const step of steps) {
      await sleep(Math.max(step.at * 1000 - (Date.now() - start), 0));
      if (stop()) return;
      flash.at = step.percent / 100;
      try {
        await this.typeLevel(flash.fixtures, step.percent);
        flash.sent = true;
      } catch (error) {
        flash.sent ||= error.maybe === true;
        throw error;
      }
      this.level.wasSet(new Map(flash.fixtures.map((f) => [f, flash.at]))).landed();
    }
  }

  async endFlash() {
    const { flash } = this;
    if (!flash || flash.ending) return;
    flash.ending = true;
    await flash.going.catch(() => {});
    if (!flash.sent) {   // the desk never got the 0%, so there's nothing to put back
      this.flash = null;
      flash.done();
      return;
    }
    const moved = () => !same(this.facts.selected, flash.fixtures);
    if (flash.seconds && !moved() && this.linkState().state === 'ok') {
      await this.ramp(flash, flash.level, moved).catch(() => {});
    }
    // Then the levels themselves, tried until they're typed: these lights are
    // at 0%. Named when the selection has changed or they weren't all alike.
    const names = keys.selectionText(flash.fixtures);
    const were = flash.level == null ? 'their own levels' : `${Math.round(flash.level * 100)}%`;
    const started = Date.now();
    let back = false;
    while (!back) {
      const [first] = flash.fixtures, reading = this.level.live.get(first);
      back = Boolean(this.alarm && reading && reading.at > started + 1000 && Math.abs(reading.level - flash.levels.get(first)) < 0.04);
      if (back) break;
      const named = moved() || flash.level == null;
      try {
        if (!named) await this.typeLevel(flash.fixtures, Math.round(flash.level * 100), { must: true, level: null });
        else if (!flash.back) break;   // far too long a list to name
        else await this.inTurn(() => this.typeLevels(flash.back), { must: true });
        this.level.wasSet(flash.levels).landed();
        back = true;
      } catch (error) {
        if (!named && moved()) continue;
        this.log(`Putting ${names} back to ${were}: ${error.message}`);
        this.alarm = `${names} may still be at 0%. Trying to put back to ${were}...`;
        this.changed();
        if (Date.now() - started > RESTORE_TRIES || this.stopped) break;
        await sleep(700);
      }
    }
    this.alarm = back ? null : `${names} may still be at 0%. Put back to ${were} on the desk.`;
    this.flash = null;
    flash.done();
    this.changed();
  }

  dismiss() {
    this.problem = null;
    if (!this.flash) this.alarm = null;
    this.changed();
  }

  // --- Cues, colours, groups and masters ---

  /** Fires a cue, or releases it if it's live. */
  async latchGo(titanId) {
    this.need('titan');
    if (Date.now() - this.facts.cuesAt > CUES_FRESH) await this.readCues(true);
    if (Date.now() - this.facts.cuesAt > CUES_FRESH) throw new Error("Not sent: Titan didn't say whether that cue is running");
    const live = this.facts.active.has(titanId);
    const answer = await this.titan.perform({ type: live ? 'releaseHandle' : 'fireHandle', titanId });
    if (!answer.ok) throw new Error(answer.error);
    // Shown now, so a quick second press doesn't fire it again.
    if (live) this.facts.active.delete(titanId); else this.facts.active.add(titanId);
    this.cuesTouched = Date.now();
  }

  /** On the WebAPI's own programmer, so its selection is set first, every
   * time: an iPad shares that user and may have moved it. */
  async colour(kelvin) {
    this.need('titan');
    const fixtures = this.facts.selected;
    if (!fixtures.length) throw new Error('Nothing selected');
    const selected = await this.titan.selectFixtures(fixtures);
    if (!selected.ok) throw new Error(selected.error);
    const answer = await this.titan.colourTemperature(kelvin);
    if (!answer.ok) throw new Error(answer.error);
    if (same(fixtures, this.facts.selected)) this.facts.kelvin = kelvin;
  }

  async setMaster(titanId, level) {
    this.need('titan');
    const answer = await this.titan.setMaster(titanId, level);
    if (!answer.ok) throw new Error(answer.error);
    const master = this.facts.masters?.find((m) => m.titanId === titanId);
    if (master) master.level = level;
  }

  async setFade(view, seconds) {
    const { slot, fadeOut } = view.overlay;
    const cue = this.deck.profile.cueSlots.find((s) => s.slot === slot)?.cue;
    this.need('host');
    this.deck.showPage(view, view.page);
    if (!cue) return;
    const answer = await this.host.cueFade(cue.titanId, fadeOut, seconds);
    if (!answer?.ok) throw new Error(answer?.message ?? "TitanDeck Host couldn't set the fade");
    cue[fadeOut ? 'fadeOut' : 'fadeIn'] = seconds;
    this.saveLayout();
  }

  /** Titan says which fixtures the group has; they're typed on the desk. */
  async pickGroup(view, titanId) {
    this.need('host');
    const before = this.facts.selected;
    const answer = await this.host.groupFixtures(titanId, this.facts.groupNumbers.get(titanId) ?? null);
    if (!answer?.ok || !answer.fixtures?.length) throw new Error(`Group not selected: ${answer?.message || "Titan didn't give its fixtures"}`);
    if (!same(before, this.facts.selected)) throw new Error('Group not selected: the selection changed meanwhile');
    const echo = await this.selectOnDesk(answer.fixtures);
    this.facts.line = '';
    this.select(answer.fixtures);
    if (view.overlay?.kind === 'groups') this.deck.showPage(view, view.page);
    this.deck.selectionArrived(view);
    await this.checkSelected(answer.fixtures, before, echo);
  }

  opened(overlay) {
    if (overlay.kind === 'masters') this.readMasters().catch(() => {});
    if (overlay.kind === 'groups') this.readGroups(overlay.set).catch(() => {});
    if (overlay.kind === 'titanPages') this.readCues(true).catch(() => {});
    if (overlay.kind === 'colour') this.readKelvin().catch(() => {});
  }

  // --- Reading ---

  async followSelection() {
    if (!this.link.host || !this.link.paired || !this.pairing) return;
    const answer = await this.host.selection().catch(() => null);
    if (!answer) return;
    const linked = answer.enabled && answer.linked;
    const fixtures = linked ? answer.fixtures ?? [] : null;
    this.citp.linked = linked;
    this.citp.fixtures = fixtures;
    // The newest selection wins: the desk's only when it has changed.
    // One of our own coming back late isn't a change; looked at again next time.
    const { followed } = this.citp;
    if (!fixtures || (followed && same(followed, fixtures)) || this.echoes.isStale(fixtures)) return;
    this.citp.followed = fixtures;
    if (same(fixtures, this.facts.selected)) return;
    this.select(sameSet(fixtures, this.facts.selected) ? this.facts.selected : fixtures);
    if (fixtures.length && !this.facts.line && !this.down.size) this.deck.selectionArrived();
    this.changed();
  }

  async readLevel() {
    const fixtures = this.facts.selected;
    if (!this.link.host || !this.link.paired || !this.pairing || !fixtures.length) return;
    const answer = await this.host.levels(fixtures).catch(() => null);
    if (!same(fixtures, this.facts.selected)) return;
    const read = new Map((answer?.fixtures ?? []).map((f) => [f.user, f]));
    for (const f of fixtures.toReversed()) this.level.read(f, read.get(f)?.level ?? null, read.get(f)?.why ?? answer?.problem ?? null);
  }

  async readCues(now = false) {
    const wanted = now || this.deck.profile.cueSlots.length || this.deck.profile.pages.some((p) =>
      p.keys.some((k) => ['playbackGo', 'fireHandle'].includes(k.action?.type)));
    if (!wanted || !this.link.titan || !this.pairing) return;
    const asked = Date.now();
    const handles = await this.titan.handles('Playbacks');
    if (!handles || asked < (this.cuesTouched ?? 0)) return;   // a press since: this is how it was
    const live = handles.filter((h) => h.active);
    const active = new Set(live.map((h) => h.titanId)), activeNumbers = new Set(live.map((h) => h.userNumber));
    const cues = handles.filter((h) => h.titanId != null).sort((a, b) => a.page - b.page || a.index - b.index);
    Object.assign(this.facts, { active, activeNumbers, cues, cuesAt: Date.now() });
    this.changed();
  }

  async readWorkspaces() {
    if (!this.link.titan || !this.pairing) return;
    const handles = await this.titan.handles('Workspaces');
    if (!handles) return;
    this.facts.workspaces = new Map(handles.filter((h) => h.userNumber != null).map((h) => [h.userNumber, h.legend]));
    this.changed();
  }

  async readMasters() {
    const handles = await this.titan.handles('Playbacks', MASTERS_PAGE);
    if (!handles) return;
    const masters = handles.filter((h) => h.titanId != null && h.index < MASTER_FADERS).sort((a, b) => a.index - b.index)
      .map((h) => ({ titanId: h.titanId, name: h.legend.trim() || `Fader ${h.index + 1}`, level: h.level }));
    this.facts.masters = masters;
    this.changed();
    for (const master of masters) if (master.level == null) { master.level = await this.titan.masterLevel(master.titanId); this.changed(); }
  }

  async readGroups(set) {
    for (const name of ['Groups', 'Group']) {
      const handles = await this.titan.handles(name, setTitanPage(this.facts.groupSets, set));
      if (!handles) continue;
      for (const h of handles) if (h.titanId != null && h.userNumber != null) this.facts.groupNumbers.set(h.titanId, h.userNumber);
      this.facts.groups.set(set, handles.filter((h) => h.titanId != null).sort((a, b) => a.index - b.index)
        .map((h) => ({ titanId: h.titanId, name: h.legend.trim() || `Group ${h.userNumber ?? h.index + 1}` })));
      break;
    }
    this.changed();
  }

  /** The colour temperature Titan shows lit for the selection, if it says. */
  async readKelvin() {
    const lit = (await this.titan.handles('Colours') ?? []).filter((p) => p.active).map((p) => legendKelvin(p.legend)).filter(Boolean);
    if (lit.length === 1 && this.facts.selected.length) { [this.facts.kelvin] = lit; this.changed(); }
  }

  // --- Layouts ---

  /** Reads a shared layout's parts in. Returns its profile, or throws. */
  takeLayout({ deck }) {
    const profile = readProfile(deck?.profile);
    this.facts.groupSets = readGroupSets(deck.groupSets);
    this.fadeRules = (Array.isArray(deck.flashFadeRules) ? deck.flashFadeRules : [])
      .filter((r) => [r?.from, r?.to, r?.seconds].every(Number.isFinite) && r.seconds <= 60);
    this.facts.heldColour = /^#[0-9a-f]{6}$/i.test(deck.heldColour ?? '') ? deck.heldColour : '#FFB300';
    return profile;
  }

  useLayout(layout) {
    if (this.flash) throw new Error('Let go of the 0% key first.');
    const profile = this.takeLayout(layout);   // throws before anything's changed
    this.letGo(() => true);
    this.layout = { revision: layout.revision ?? null, from: layout.from ?? null };
    this.newLayout = null;
    this.latched.clear();
    this.facts.groups.clear();
    this.deck.setProfile(profile);
    this.saveLayout();
    this.log(`Keys loaded: ${profile.name}`);
    this.changed();
  }

  /** A profile file exported from TitanDeck. The rest stays as it is. */
  importProfile(profile) {
    readProfile(profile);
    this.useLayout({ deck: { profile, groupSets: this.facts.groupSets, flashFadeRules: this.fadeRules, heldColour: this.facts.heldColour }, from: 'a file' });
  }

  saveLayout() {
    this.store.write('layout', { ...this.layout, deck: {
      profile: encodeProfile(this.deck.profile), groupSets: this.facts.groupSets, flashFadeRules: this.fadeRules, heldColour: this.facts.heldColour,
    } });
  }

  /** Keys sent from a TitanDeck. The first lot load by themselves; after that
   * they wait for a tap, so the keys never change under someone's hand. */
  async readSharedLayout() {
    if (!this.link.host || !this.link.paired || !this.pairing) return;
    const have = this.newLayout?.revision ?? this.layout.revision;
    const shared = await this.host.sharedDeck(have).catch(() => null);   // an older Host has none
    if (!shared?.deck || !shared.revision || shared.revision === have) return;
    const layout = { deck: shared.deck, revision: shared.revision, from: shared.sharedBy || 'TitanDeck' };
    try { readProfile(layout.deck.profile); } catch { return; }
    if (this.layout.from || this.flash) this.newLayout = layout;
    else this.useLayout(layout);
    this.changed();
  }

  loadNewLayout() { if (this.newLayout) this.useLayout(this.newLayout); }

  // --- What the page draws ---

  snapshot() {
    const { facts } = this, { level, live, mixed } = this.level.current(facts.selected);
    const heldSpots = new Set([...this.down.values()].map((h) => h.spot));
    return {
      link: this.linkState(),
      locked: this.locked,
      paired: this.pairing ? { address: this.pairing.address, name: this.pairing.hostName } : null,
      selection: facts.selected.length ? keys.selectionText(facts.selected, 2) : null,
      selected: facts.selected.length,
      level: level == null ? null : Math.round(level * 100), live, mixed,
      line: facts.line.replaceAll('>', ' THRU ').replaceAll('@', ' @ ').trim(),
      problem: this.problem, alarm: this.alarm,
      newLayout: this.newLayout?.from ?? null,
      layout: { name: this.deck.profile.name, from: this.layout.from },
      pages: this.deck.profile.pages.length, shape: geometry(this.deck.profile),
      settings: this.settings, lockChoices: LOCK_CHOICES, clearHold: CLEAR_HOLD,
      views: this.deck.views.map((_, n) => this.deck.draw(n, (number, key) => ({
        held: heldSpots.has(this.spot(number, key)),
        latched: key.pressedStyle?.mode === 'latch' && this.latched.has(key.id),
        result: { true: 'ok', false: 'failed' }[this.results.get(this.spot(number, key))?.ok] ?? null,
      }))),
    };
  }

  /** The short answer, for the cart's dashboard. */
  summary() {
    const { state, text } = this.linkState();
    return { type: 'titandeck', link: state, locked: this.locked, text: this.alarm ?? text };
  }
}

/** Back to the JSON TitanDeck writes, so what's saved reads in the same way. */
export function encodeProfile(profile) {
  return {
    ...profile,
    pages: profile.pages.map((page) => ({ name: page.name, keys: page.keys.map(({ id, action, ...key }) => {
      if (!action) return { ...key, action: null };
      const { type, value, ...args } = action;
      return { ...key, action: { [type]: value === undefined ? args : { ...args, _0: value } } };
    }) })),
  };
}
