// What's waiting for its turn at the desk, one thing at a time and in order:
// lines to type, and anything else that mustn't overtake them (CLEAR). A line
// is typed once: never resent, and never typed late. Only putting a
// hold-for-0% back (`must`) may wait for as long as it takes.

/** Longest a line waits for its turn before it's dropped, in ms. */
export const STALE = 1500;

export class Typing {
  /** `send(keys, selected)` resolves once they're typed on the desk, or throws why not. */
  constructor(send, { stale = STALE, now = Date.now } = {}) {
    Object.assign(this, { send, stale, now });
    this.waiting = [];
    this.running = false;
  }

  /**
   * `work` is the keys to type, or a function to run in its turn.
   * Resolves {ok, error}. `level` is the fixtures a line only sets the level
   * of, in order: one still waiting is replaced by the next for the same fixtures, so
   * quick nudges don't queue up.
   * `check` runs just before typing and says why not to, if there's a reason.
   */
  add(work, { level = null, must = false, check = null } = {}) {
    return new Promise((done) => {
      let resolve = done;
      const last = this.waiting.at(-1);
      if (level && last?.level?.join() === level.join() && !last.must) {
        this.waiting.pop();
        const mine = resolve;
        resolve = (result) => { last.resolve({ ...result, replaced: true }); mine(result); };   // it went if this one does
      }
      this.waiting.push({ work, level, must, check, resolve, at: this.now() });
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
        await (typeof line.work === 'function' ? line.work() : this.send(line.work, line.level));
        line.resolve({ ok: true, error: null });
      } catch (error) {
        // No answer isn't a no: it may have been typed.
        line.resolve({ ok: false, error: typeof line.work === 'function' ? error.message : `Not typed on the desk: ${error.message}`, maybe: error.unsure === true });
        // What was pressed on the strength of it gets to hear first.
        await new Promise((resolve) => { setImmediate(resolve); });
      }
    }
    this.running = false;
  }
}
