// Lines waiting to be typed on the desk, one at a time and in order. A line
// is typed once: never resent, and never typed late. Only putting a
// hold-for-0% back (`must`) may wait for as long as it takes.

/** Longest a line waits for its turn before it's dropped, in ms. */
export const STALE = 1500;

export class Typing {
  /** `send(keys)` resolves once they're typed on the desk, or throws why not. */
  constructor(send, { stale = STALE, now = Date.now } = {}) {
    Object.assign(this, { send, stale, now });
    this.waiting = [];
    this.running = false;
  }

  /**
   * Resolves {ok, error}. `level` is the fixtures a line only sets the level
   * of: one still waiting is replaced by the next for the same fixtures, so
   * quick nudges don't queue up.
   * `check` runs just before typing and says why not to, if there's a reason.
   */
  add(keys, { level = null, must = false, check = null } = {}) {
    return new Promise((resolve) => {
      const last = this.waiting.at(-1);
      if (level && last?.level === level && !last.must) {
        this.waiting.pop();
        last.resolve({ ok: true, error: null, replaced: true });
      }
      this.waiting.push({ keys, level, must, check, resolve, at: this.now() });
      if (!this.running) this.run();
    });
  }

  async run() {
    this.running = true;
    while (this.waiting.length) {
      const line = this.waiting.shift();
      const problem = !line.must && this.now() - line.at > this.stale
        ? 'The desk was too slow, so this was dropped instead of going in late' : line.check?.();
      if (problem) { line.resolve({ ok: false, error: problem }); continue; }
      try {
        await this.send(line.keys);
        line.resolve({ ok: true, error: null });
      } catch (error) {
        // No answer isn't a no: it may have been typed.
        line.resolve({ ok: false, error: `Not typed on the desk: ${error.message}`, maybe: error.unsure === true });
      }
    }
    this.running = false;
  }
}
