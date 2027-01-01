// The selected fixtures' level: read live when TitanDeck Host can, else what
// was last typed from here (App/LiveIntensity.swift, DeckProgrammer).

const FOLLOWS = 0.04;      // how near a reading has to be to what was set
const SETTLE = 3000;       // how long the desk gets to get there
const TYPED_WINS = 2000;   // just typed: the reading may not have caught up

export class Level {
  constructor(now = Date.now) {
    this.now = now;
    this.typed = new Map();   // fixture -> level, as typed from here
    this.live = null;         // {fixture, level, at}
    this.set = null;          // {key, level, at}: the last level sent
    this.trusted = true;
    this.why = null;
  }

  /** A level went to these fixtures. */
  wasSet(fixtures, level) {
    for (const f of fixtures) this.typed.set(f, level);
    this.set = { key: fixtures.join(), level, at: this.now() };
  }

  forget() { this.typed.clear(); this.set = null; }

  /** A reading for the first selected fixture (null: none to be had, and why). */
  read(fixture, level, why = null) {
    this.why = why;
    this.live = level == null ? null : { fixture, level, at: this.now() };
    if (level == null || !this.set) return;
    // A reading that doesn't go where the level was put isn't this level (a
    // group master, a dimmer curve): a nudge worked out from it could go the
    // wrong way.
    if (Math.abs(level - this.set.level) <= FOLLOWS) this.trusted = true;
    else if (this.now() - this.set.at > SETTLE && this.now() - this.set.at < SETTLE * 2) this.trusted = false;
  }

  selectionChanged() { this.live = null; this.trusted = true; }

  /** {level, live} for a selection, or {level: null}. */
  current(fixtures) {
    if (!fixtures.length) return { level: null, live: false };
    const same = this.set?.key === fixtures.join();
    if (same && this.now() - this.set.at < TYPED_WINS) return { level: this.set.level, live: false };
    const { live } = this;
    if (live && this.trusted && live.fixture === fixtures[0] && this.now() - live.at < 3000) return { level: live.level, live: true };
    const typed = new Set(fixtures.map((f) => this.typed.get(f) ?? null));
    return { level: typed.size === 1 ? [...typed][0] : null, live: false };
  }
}
