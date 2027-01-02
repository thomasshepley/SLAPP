// Each fixture's level: read live when TitanDeck Host can, else what was last
// typed from here (App/DeskHold.swift, LiveIntensity.swift).

const FOLLOWS = 0.04;      // how near a reading has to be to what was set
const ONE_LEVEL = 0.015;   // readings this close together are the same level
const SETTLE = 3000;       // how long the desk gets to get there
const TYPED_WINS = 2000;   // just typed: the reading may not have caught up

export class Level {
  constructor(now = Date.now) {
    this.now = now;
    this.typed = new Map();      // fixture -> {level, at, seen}: as set from here
    this.live = new Map();       // fixture -> {level, at}
    this.distrusted = new Set(); // whose reading never got to what was set
    this.why = null;
  }

  /** Levels on their way (fixture -> 0...1): the next key works from them
   * straight away. Call `landed` once the desk has them, or `refused`. */
  wasSet(levels) {
    const set = new Map([...levels].map(([f, level]) => [f, { level, at: this.now(), seen: false, before: this.typed.get(f) }]));
    for (const [f, entry] of set) this.typed.set(f, entry);
    return {
      // A reading gets its time to catch up from now.
      landed: () => { for (const entry of set.values()) Object.assign(entry, { at: this.now(), before: null }); },
      refused: () => {
        for (const [f, entry] of set) {
          entry.refused = true;
          if (this.typed.get(f) !== entry) continue;   // set again since
          let { before } = entry;
          while (before?.refused) before = before.before;
          if (before) this.typed.set(f, before); else this.typed.delete(f);
        }
      },
    };
  }

  /** Says later whether any level these are worked out from was refused. */
  basis(fixtures) {
    const from = fixtures.map((f) => this.typed.get(f));
    return () => from.some((entry) => entry?.refused);
  }

  forget(fixtures = [...this.typed.keys()]) { for (const f of fixtures) this.typed.delete(f); }

  /** A reading (null: none to be had, and why). */
  read(fixture, level, why = null) {
    this.why = why;
    if (level == null) { this.live.delete(fixture); return; }
    this.live.set(fixture, { level, at: this.now() });
    const set = this.typed.get(fixture);
    if (!set || set.seen) return;
    // A reading that doesn't go where the level was put isn't this level (a
    // group master, a dimmer curve): a nudge worked out from it could go the
    // wrong way.
    if (Math.abs(level - set.level) <= FOLLOWS) { set.seen = true; this.distrusted.delete(fixture); }
    else if (this.now() - set.at > SETTLE && this.now() - set.at < SETTLE * 2) this.distrusted.add(fixture);
  }

  /** {level, live} of one fixture; level null when there's no telling. */
  of(fixture) {
    const set = this.typed.get(fixture), live = this.live.get(fixture);
    if (set && !set.seen && this.now() - set.at < TYPED_WINS) return { level: set.level, live: false };
    if (live && !this.distrusted.has(fixture) && this.now() - live.at < 3000) return { level: live.level, live: true };
    return { level: set?.level ?? null, live: false };
  }

  /** A selection's levels. `levels` has every fixture's, or is null when that
   * isn't known; `mixed` when they differ (`level` is then the first one's).
   * One that can't be read is taken to match the rest when the rest agree. */
  current(fixtures) {
    const each = fixtures.map((f) => this.of(f));
    const known = each.map((e) => e.level).filter((l) => l != null);
    if (!known.length) return { level: null, live: false, mixed: false, levels: null };
    const mixed = Math.max(...known) - Math.min(...known) > ONE_LEVEL;
    const all = known.length === fixtures.length;
    return {
      level: each[0].level ?? (mixed ? null : known[0]), live: each[0].live, mixed,
      levels: mixed ? (all ? new Map(fixtures.map((f, i) => [f, each[i].level])) : null) : new Map(fixtures.map((f) => [f, known[0]])),
    };
  }
}
