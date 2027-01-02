// Keypad lines as the keys TitanDeck Host types on the desk, and numbers in
// and out of them (App/DeskKeys.swift, Deck/DeckFlow.swift). Pure. Keep the
// key names in step with TitanDeckHost/src/Core/Titan/DeskKeys.cs.

/** The most keys the Host takes in one go. */
export const MAX_DESK_KEYS = 32;
/** The longest line the keypad builds. */
export const MAX_LINE = 32;
const MAX_THRU = 10000;

/** "101@50" as 1 0 1 @ 5 0 enter; ">" is THRU. Null for anything else. */
export function lineKeys(text) {
  const keys = [];
  for (const c of text) {
    if ((c >= '0' && c <= '9') || c === '@') keys.push(c);
    else if (c === '>') keys.push('thro');
    else return null;
  }
  return keys.length ? [...keys, 'enter'] : null;
}

/** The fixtures a line names before its "@": "1>3@50" is [1, 2, 3]. Null for none. */
export function typedFixtures(text) {
  const parts = text.split('@')[0].split('>');
  if (parts.length > 2 || parts.some((p) => !/^\d+$/.test(p))) return null;
  const [first, last] = [Number(parts[0]), Number(parts.at(-1))];
  if (Math.abs(last - first) >= MAX_THRU) return null;
  const count = Math.abs(last - first) + 1, step = last < first ? -1 : 1;
  return Array.from({ length: count }, (_, i) => first + i * step);
}

/** The level a line sets, in percent: "101@50" is 50, "@@" full. Null for
 * none, or one digit (5% or 50% by a Titan user setting). */
export function typedLevel(text) {
  if (text.endsWith('@@')) return 100;
  const at = text.lastIndexOf('@');
  const digits = at < 0 ? '' : text.slice(at + 1);
  return /^\d{2,}$/.test(digits) ? Math.min(Number(digits), 100) : null;
}

const clampPercent = (percent) => Math.round(Math.min(Math.max(percent, 0), 100));

/** "@ 50 Enter". 1-9 go as two digits: Avolites reads "@ 5" as 50%. */
export function levelKeys(percent) {
  const whole = clampPercent(percent);
  return ['@', ...(whole >= 1 && whole <= 9 ? `0${whole}` : String(whole)), 'enter'];
}

export const nudged = (percent, by) => clampPercent(percent + by);

/** Runs of consecutive numbers, in the order given: [[1, 10], [15, 15]]. */
export function runs(fixtures) {
  const out = [];
  for (const n of fixtures) {
    if (out.length && out.at(-1)[1] + 1 === n) out.at(-1)[1] = n;
    else out.push([n, n]);
  }
  return out;
}

/** Fixtures selected on the desk: "1 THRU 10 AND 15 Enter". */
export function selectingKeys(fixtures) {
  const sorted = [...new Set(fixtures.filter((n) => n > 0))].sort((a, b) => a - b);
  const keys = [];
  for (const [first, last] of runs(sorted)) {
    if (keys.length) keys.push('and');
    keys.push(...String(first));
    if (last > first) keys.push(last === first + 1 ? 'and' : 'thro', ...String(last));
  }
  return keys.length ? [...keys, 'enter'] : [];
}

/** The most keys one press may take to put lights at different levels. */
const MAX_SPREAD = 96;

/** Fixtures (fixture -> percent) each to its own level: a line for every
 * level, naming its fixtures, as [{fixtures, keys}]. Null when there are so
 * many levels it'd take too long. */
export function levelLines(percents) {
  const byLevel = new Map();
  for (const [fixture, percent] of percents) byLevel.set(percent, [...(byLevel.get(percent) ?? []), fixture]);
  const lines = [...byLevel].sort(([a], [b]) => a - b)
    .map(([percent, fixtures]) => ({ fixtures, keys: [...selectingKeys(fixtures).slice(0, -1), ...levelKeys(percent)] }));
  return lines.reduce((n, line) => n + line.keys.length, 0) <= MAX_SPREAD ? lines : null;
}

/** A faded flash as levels typed in steps: about three a second, 12 at most,
 * ending exactly on `to` (percent). */
export function rampSteps(from, to, seconds) {
  const count = Math.max(1, Math.min(Math.trunc(seconds / 0.35), 12));
  const steps = [];
  let before = Math.round(from);
  for (let i = 1; i <= count; i++) {
    const percent = clampPercent(from + ((to - from) * i) / count);
    if (percent === before) continue;
    steps.push({ at: (seconds * (i - 1)) / count, percent });
    before = percent;
  }
  return steps;
}

/** How long the Host is given to type and confirm this many keys, in ms. */
export const typingPatience = (count) => 5500 + 90 * count;

const runText = ([a, b]) => (a === b ? `${a}` : `${a}-${b}`);

/** "101-110, 115 +12" for the top bar. */
export function selectionText(fixtures, most = 4) {
  const all = runs(fixtures);
  const shown = all.slice(0, most);
  const more = fixtures.length - shown.reduce((n, [a, b]) => n + b - a + 1, 0);
  return shown.map(runText).join(', ') + (more > 0 ? ` +${more}` : '');
}

/** The selection strip's keys from run `offset`, and where a tap moves it. */
export function selectionStrip(fixtures, offset, slots) {
  const all = runs(fixtures);
  const start = offset < all.length ? offset : 0;
  const rest = all.slice(start);
  const pad = (labels) => [...labels, ...Array(Math.max(slots - labels.length, 0)).fill('')];
  if (rest.length <= slots) return { labels: pad(rest.map(runText)), next: 0 };
  const shown = rest.slice(0, slots - 1);
  const more = rest.slice(slots - 1).reduce((n, [a, b]) => n + b - a + 1, 0);
  return { labels: [...shown.map(runText), `+${more}\nmore`], next: slots > 1 ? start + shown.length : 0 };
}
