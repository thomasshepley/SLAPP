// Tells the desk's own selection changes from ours coming back late
// (SelectionEchoes in App/DeskHold.swift). CITP answers a moment behind: after
// "101 Enter", "102 Enter" it says 101 and then 102, and following it back to
// 101 in between would nudge the wrong light.

const WINDOW = 3000;

export class Echoes {
  constructor(now = Date.now) { this.now = now; this.sent = []; }

  /** These are about to be selected from here. `passing` is one only on the
   * way to putting something back. Returns {landed, failed} to call after. */
  expect(fixtures, passing = false) {
    const echo = { fixtures: new Set(fixtures), at: Infinity, passing };
    this.sent.push(echo);
    return {
      landed: () => { echo.at = this.now(); },
      failed: () => { this.sent = this.sent.filter((e) => e !== echo); },
      isLatest: () => this.sent.findLast((e) => !e.passing) === echo,
    };
  }

  /** The desk says this is selected, but it's an earlier one of ours. */
  isStale(reported) {
    this.sent = this.sent.filter((e) => this.now() - e.at <= WINDOW);
    const is = (echo) => echo.fixtures.size === new Set(reported).size && reported.every((f) => echo.fixtures.has(f));
    const latest = this.sent.findLast((e) => !e.passing);
    if (latest && is(latest)) return false;
    return this.sent.some((e) => e !== latest && is(e));
  }
}
