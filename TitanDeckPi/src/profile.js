// Deck profiles: the same JSON TitanDeck exports (Deck/DeckProfile.swift), the
// shipped default, and the grid a deck is laid out on. Pure.

export const COLOURS = {
  go: '#1E7D32', release: '#B23B1E', page: '#2D4FA3', digit: '#000000', menu: '#6A3FA0',
  layout: '#0E7C86', back: '#3A3A3C', assign: '#B23B1E', rig: '#7A5C00', masters: '#3D2E6B',
  group: '#1E5E3A', selection: '#0E5560', grey: '#3A3A3C',
};

/** Swift writes an enum case as {"playbackGo":{"userNumber":6}} and an
 * unnamed value as "_0". Here it's {type: 'playbackGo', userNumber: 6}, and
 * the unnamed value is `value`. Null for anything that isn't an action. */
export function decodeAction(raw) {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return null;
  const names = Object.keys(raw);
  if (names.length !== 1) return null;
  const args = raw[names[0]];
  if (!args || typeof args !== 'object' || names[0] === 'choice') return null;
  const { _0, ...rest } = args;
  const action = { ...rest, type: names[0] };
  if (_0 !== undefined) action.value = _0;
  return (NEEDS[action.type] ?? []).every((name) => Number.isFinite(action[name])) ? action : null;
}

/** The numbers an action can't do without. */
const NEEDS = {
  playbackGo: ['userNumber'], playbackRelease: ['userNumber'], setFaderLevel: ['userNumber', 'level'], runMacro: ['id'],
  switchPage: ['value'], keypadDigit: ['value'], adjustIntensity: ['percent'], colourTemperature: ['kelvin'],
  recallWorkspace: ['userNumber'], cueGo: ['slot'], cueFade: ['slot'], fireHandle: ['titanId'], releaseHandle: ['titanId'],
  setGroupMaster: ['titanId', 'level'],
};

/** A key with a decoded action, for the pages built here. */
export const key = (index, label, colorHex, action = null, sfSymbol = null) =>
  ({ id: null, index, label, colorHex, sfSymbol, emoji: null, action, pressedStyle: null });

/** How many keys across, for a deck of this size in landscape. */
export function gridColumns(count) {
  return { 32: 8, 15: 5, 8: 4, 6: 3 }[count] ?? Math.max(1, Math.ceil(Math.sqrt(count)));
}

/** Columns and rows as you look at the deck (DeckGeometry). */
export function geometry(profile) {
  const columns = gridColumns(profile.keyCount);
  const rows = Math.ceil(profile.keyCount / columns);
  return profile.orientation === 'landscape' ? { columns, rows } : { columns: rows, rows: columns };
}

/** The shipped 15-key layout: 3 wide, 5 high. */
export const isThreeWide = (profile) => profile.keyCount === 15 && geometry(profile).columns === 3;

const text = (value, most = 200) => (typeof value === 'string' ? value.slice(0, most) : null);
const colour = (value, otherwise) => (/^#[0-9a-f]{6}$/i.test(value ?? '') ? value : otherwise);

function readKey(raw, id) {
  const style = raw.pressedStyle && typeof raw.pressedStyle === 'object' ? {
    mode: ['held', 'latch', 'live'].includes(raw.pressedStyle.mode) ? raw.pressedStyle.mode : 'held',
    colorHex: colour(raw.pressedStyle.colorHex, null),
    label: text(raw.pressedStyle.label),
    sfSymbol: text(raw.pressedStyle.sfSymbol),
    emoji: text(raw.pressedStyle.emoji, 16),
  } : null;
  return {
    id, index: raw.index, label: text(raw.label) ?? '', colorHex: colour(raw.colorHex, '#2A2A2A'),
    sfSymbol: text(raw.sfSymbol), emoji: text(raw.emoji, 16), action: decodeAction(raw.action), pressedStyle: style,
  };
}

/** Reads a profile TitanDeck exported. Throws an Error with words for the
 * screen when it isn't one (ProfileCoding.decode). */
export function readProfile(raw) {
  if (!raw || typeof raw !== 'object' || !Array.isArray(raw.pages) || !Number.isInteger(raw.keyCount)) {
    throw new Error("That file isn't a TitanDeck profile.");
  }
  const keyCount = Math.min(Math.max(raw.keyCount, 1), 64);
  const pages = raw.pages.slice(0, 100).map((page, number) => ({
    name: text(page?.name) ?? `Page ${number + 1}`,
    keys: (Array.isArray(page?.keys) ? page.keys : [])
      .filter((k) => k && Number.isInteger(k.index) && k.index >= 0 && k.index < keyCount)
      .map((k) => readKey(k, `${number}:${k.index}`)),
  }));
  if (!pages.length) throw new Error('That profile has no pages.');
  const cueSlots = (Array.isArray(raw.cueSlots) ? raw.cueSlots : [])
    .filter((s) => Number.isInteger(s?.slot) && Number.isInteger(s?.cue?.titanId))
    .map((s) => ({ slot: s.slot, cue: {
      titanId: s.cue.titanId, page: s.cue.page ?? 0, index: s.cue.index ?? 0, legend: text(s.cue.legend) ?? '',
      fadeIn: s.cue.fadeIn ?? null, fadeOut: s.cue.fadeOut ?? null,
    } }));
  return {
    name: text(raw.name) ?? 'Deck', keyCount, pages, cueSlots,
    orientation: ['landscape', 'portraitClockwise', 'portraitAnticlockwise'].includes(raw.orientation) ? raw.orientation : 'landscape',
  };
}

/** Roughly how a light of that colour temperature looks (DeckFlow.colourHex). */
export function kelvinColour(kelvin) {
  const t = Math.min(Math.max(kelvin, 1000), 40000) / 100;
  const clamp = (v) => Math.round(Math.min(Math.max(v, 0), 255));
  const red = t <= 66 ? 255 : clamp(329.698727446 * (t - 60) ** -0.1332047592);
  const green = t <= 66 ? clamp(99.4708025861 * Math.log(t) - 161.1195681661) : clamp(288.1221695283 * (t - 60) ** -0.0755148492);
  const blue = t >= 66 ? 255 : t <= 19 ? 0 : clamp(138.5177312231 * Math.log(t - 10) - 305.0447927307);
  return '#' + [red, green, blue].map((v) => v.toString(16).padStart(2, '0')).join('').toUpperCase();
}

const MENU = (index) => key(index, 'Menu', COLOURS.menu, { type: 'mainMenu' }, 'square.grid.2x2.fill');

/** TitanDeck's shipped 15-key portrait profile (DeckProfile.makeDefault). */
export function defaultProfile() {
  const page = (name, rows) => ({
    name,
    keys: rows.flatMap((row, r) => row.map((k, c) => (k ? { ...k, index: r * 3 + c, id: `${name}:${r * 3 + c}` } : null))).filter(Boolean),
  });
  const digit = (n) => key(0, String(n), COLOURS.digit, { type: 'keypadDigit', value: n });
  const nudge = (p) => key(0, `${p > 0 ? '+' : ''}${p}%`, p > 0 ? COLOURS.go : COLOURS.release, { type: 'adjustIntensity', percent: p });
  const cct = (k) => key(0, `${k}K`, kelvinColour(k), { type: 'colourTemperature', kelvin: k });
  const view = (n) => key(0, '', COLOURS.layout, { type: 'recallWorkspace', userNumber: n });
  const slots = [0, 1, 2];
  const clear = key(0, 'CLEAR', COLOURS.release, { type: 'keypadClear' });
  const menu = MENU(0);
  return {
    name: 'Default', keyCount: 15, orientation: 'portraitClockwise', cueSlots: [],
    pages: [
      page('Keypad', [[1, 2, 3].map(digit), [4, 5, 6].map(digit), [7, 8, 9].map(digit),
        [key(0, 'EXIT', '#8A5A00', { type: 'keypadExit' }), digit(0), key(0, 'ENTER', COLOURS.go, { type: 'keypadEnter' })],
        [clear, menu, key(0, '@', COLOURS.page, { type: 'keypadAt' })]]),
      page('Quick Keys', [[1, 5, 10].map(nudge), [-1, -5, -10].map(nudge), [], [], [clear, menu]]),
      page('Colour', [[2700, 3200, 4000].map(cct), [4500, 5600, 6000].map(cct), [6500, 7500, 10000].map(cct), [], [clear, menu]]),
      page('Playbacks', [
        slots.map((slot) => key(0, '', COLOURS.go, { type: 'cueGo', slot })),
        slots.map((slot) => key(0, '', '#1E3A5A', { type: 'cueFade', slot, fadeOut: false })),
        slots.map((slot) => key(0, '', '#5A2A1E', { type: 'cueFade', slot, fadeOut: true })),
        [null, key(0, 'CONNECT\nCUE', '#8A5A00', { type: 'connectCue' }, 'link')], [null, menu]]),
      page('Layouts', [[1, 2, 3].map(view), [4, 5, 6].map(view), [7, 8, 9].map(view), [10, 11, 12].map(view), [null, menu]]),
    ],
  };
}
