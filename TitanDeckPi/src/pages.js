// The pages TitanDeck builds itself around a profile's own: Quick Keys,
// colour, the menu, Connect Cue, masters, rig, groups (Deck/DeckFlow.swift,
// DeckCues.swift, DeckGroups.swift). Pure. Not here: FX (Test mode only on
// the iPad) and the Slate page (the cart's own tracker does that).
import { COLOURS, isThreeWide, kelvinColour, key } from './profile.js';

const choice = (name, args = {}) => ({ type: 'choice', choice: name, ...args });
const sorted = (keys) => [...keys].sort((a, b) => a.index - b.index);
const named = (profile, ...names) =>
  profile.pages.findIndex((p) => names.some((n) => n.toLowerCase() === p.name.toLowerCase()));
const pageWith = (profile, type) => profile.pages.findIndex((p) => p.keys.some((k) => k.action?.type === type));

export const keypadPage = (profile) => pageWith(profile, 'keypadDigit');
export const quickKeysPage = (profile) => named(profile, 'Quick Keys', 'Intensity');

export const percentText = (level) => (level == null ? '-' : `${Math.round(level * 100)}%`);
export const secondsText = (seconds) => `${Number(seconds.toFixed(3))}s`;
export const cueTitle = (cue) => cue.legend.trim() || `P${cue.page + 1} / ${cue.index + 1}`;
export const cueOn = (profile, slot) => profile.cueSlots.find((s) => s.slot === slot)?.cue ?? null;

/** The Menu key goes bottom middle on the 15-key deck, else on the last key. */
function withMenuKey(keys, profile) {
  const spot = isThreeWide(profile) ? 13 : profile.keyCount - 1;
  return [...keys.filter((k) => k.action?.type !== 'mainMenu' && k.index !== spot),
    key(spot, 'Return to Keypad', COLOURS.page, { type: 'mainMenu' }, 'arrow.turn.down.left')];
}

function addAt(keys, extra, spot, profile) {
  const used = new Set(keys.map((k) => k.index));
  const free = spot != null && !used.has(spot) ? spot
    : Array.from({ length: profile.keyCount }, (_, i) => i).find((i) => !used.has(i));
  if (free !== undefined) keys.push({ ...extra, index: free });
}

const backKey = (profile) => key(profile.keyCount - 1, 'BACK', COLOURS.back, choice('back'), 'arrow.uturn.backward');

/** Quick Keys, with CCT, the hold for 0% and the selection strip added. */
export function selectionPage(profile) {
  let index = quickKeysPage(profile);
  if (index < 0) index = pageWith(profile, 'adjustIntensity');
  const source = index >= 0 ? profile.pages[index].keys
    : [1, 5, 10, -1, -5, -10].slice(0, profile.keyCount - 1).map((p, i) =>
      key(i, `${p > 0 ? '+' : ''}${p}%`, p > 0 ? COLOURS.go : COLOURS.release, { type: 'adjustIntensity', percent: p }));
  const three = isThreeWide(profile);
  const keys = withMenuKey(source, profile);
  const has = (type) => keys.some((k) => k.action?.type === type);
  if (!has('colourPresets')) addAt(keys, key(0, 'CCT', kelvinColour(4500), { type: 'colourPresets' }, 'thermometer.sun.fill'), three ? 14 : null, profile);
  if (!has('flashSelection')) addAt(keys, key(0, 'HOLD\nFOR 0%', '#000000', { type: 'flashSelection' }, 'lightbulb.slash.fill'), three ? 7 : null, profile);
  const used = new Set(keys.map((k) => k.index));
  const row = three && [9, 10, 11].every((i) => !used.has(i)) ? [9, 10, 11]
    : Array.from({ length: profile.keyCount }, (_, i) => i).filter((i) => !used.has(i)).slice(0, 1);
  row.forEach((spot, slot) => keys.push(key(spot, '', COLOURS.selection, choice('strip', { slot }))));
  return { name: 'Quick Keys', keys: sorted(keys) };
}

/** The colour temperatures, with a key straight back to Quick Keys. */
export function colourPage(profile) {
  let index = named(profile, 'Colour');
  if (index < 0) index = pageWith(profile, 'colourTemperature');
  const source = index >= 0 ? profile.pages[index].keys
    : [2700, 3200, 4000, 4500, 5600, 6000, 6500, 7500, 10000].slice(0, profile.keyCount - 1).map((k, i) =>
      key(i, `${k}K`, kelvinColour(k), { type: 'colourTemperature', kelvin: k }));
  const keys = withMenuKey(source, profile);
  addAt(keys, key(0, 'INTENSITY', COLOURS.go, choice('intensity'), 'slider.vertical.3'), isThreeWide(profile) ? 14 : null, profile);
  return { name: 'Colour', keys: sorted(keys) };
}

/** One key per page, then RIG, MASTERS and GROUPS. */
export function menuPage(profile) {
  const palette = ['#2D4FA3', '#1E7D32', '#8A5A00', '#6A3FA0', '#0E7C86', '#B23B1E'];
  const extras = [
    key(0, 'RIG', COLOURS.rig, choice('openRig'), 'lightbulb.max'),
    key(0, 'MASTERS', COLOURS.masters, choice('openMasters'), 'slider.vertical.3'),
    key(0, 'GROUPS', COLOURS.group, choice('openGroups'), 'square.stack.3d.up'),
  ].slice(Math.max(4 - profile.keyCount, 0));
  const start = Math.min(profile.pages.length, profile.keyCount - extras.length);
  const keys = profile.pages.slice(0, start).map((page, i) =>
    key(i, page.name, palette[i % palette.length], { type: 'switchPage', value: i }));
  extras.forEach((extra, i) => keys.push({ ...extra, index: start + i }));
  return { name: 'Main Menu', keys };
}

export function rigPage(profile, highlightOn) {
  const keys = [
    key(0, 'FIX -1', COLOURS.page, { type: 'previousFixture' }, 'chevron.left'),
    key(1, highlightOn ? 'HI LIGHT\nON' : 'HI LIGHT', highlightOn ? '#E0A800' : COLOURS.rig, { type: 'toggleHighlight' }, 'lightbulb.max'),
    key(2, 'FIX +1', COLOURS.page, { type: 'nextFixture' }, 'chevron.right'),
    key(3, 'ALL', COLOURS.rig, { type: 'allFixtures' }, 'square.grid.3x3.fill'),
  ].slice(0, Math.max(profile.keyCount - 1, 0));
  return { name: 'Rig', keys: sorted(withMenuKey(keys, profile)) };
}

/** Group masters are faders 1-10 of Titan's playback page 60. */
export const MASTERS_PAGE = 59;
export const MASTER_FADERS = 10;

export function mastersPage(profile, masters) {
  const room = isThreeWide(profile) ? 12 : profile.keyCount - 1;
  const keys = (masters ?? []).slice(0, Math.min(room, MASTER_FADERS)).map((m, i) =>
    key(i, `${m.name}\n${percentText(m.level)}`, COLOURS.masters, choice('pickMaster', { titanId: m.titanId })));
  if (!keys.length) keys.push(key(0, masters ? 'No masters\non page 60' : 'Loading...', COLOURS.grey));
  return { name: 'Masters', keys: sorted(withMenuKey(keys, profile)) };
}

export function masterLevelPage(profile, master) {
  const current = master?.level == null ? null : Math.round(master.level * 10);
  const keys = Array.from({ length: 11 }, (_, i) => i).slice(0, profile.keyCount - 1).map((i) =>
    key(i, `${i * 10}%`, i === current ? COLOURS.go : COLOURS.masters, choice('masterLevel', { level: i / 10 })));
  return { name: master ? `${master.name} ${percentText(master.level)}` : 'Master', keys: [...keys, backKey(profile)] };
}

// --- Connect Cue ---

export function connectPage(profile, pageIndex) {
  const page = profile.pages[pageIndex];
  const keys = [];
  for (const k of page.keys) {
    const { type, slot, fadeOut } = k.action ?? {};
    const cue = cueOn(profile, slot);
    if (type === 'cueGo') keys.push(key(k.index, cue ? `PICK\n${cueTitle(cue)}` : `PICK\nGO ${slot + 1}`, COLOURS.assign, choice('assignSlot', { slot })));
    else if (type === 'cueFade' && !fadeOut && cue) keys.push(key(k.index, `UNASSIGN\n${slot + 1}`, COLOURS.back, choice('unassignSlot', { slot })));
    else if (type === 'connectCue') keys.push(key(k.index, 'DONE', COLOURS.go, choice('back')));
  }
  if (!keys.some((k) => k.action.choice === 'back')) {
    const spot = page.keys.find((k) => k.action?.type === 'mainMenu')?.index ?? profile.keyCount - 1;
    keys.push(key(spot, 'DONE', COLOURS.go, choice('back')));
  }
  return { name: 'Connect Cue', keys };
}

export function titanPagesPage(profile, cues, first) {
  const pages = [...new Set(cues.map((c) => c.page))].sort((a, b) => a - b);
  const back = profile.keyCount - 1;
  const room = pages.length > back ? Math.max(back - 1, 0) : back;
  const start = first < pages.length ? first : 0;
  const keys = pages.slice(start, start + room).map((page, i) => {
    const count = cues.filter((c) => c.page === page).length;
    return key(i, `PAGE ${page + 1}\n${count} cue${count === 1 ? '' : 's'}`, COLOURS.page, choice('titanPage', { page }));
  });
  if (pages.length > room && back > 0) {
    const next = start + room < pages.length ? start + room : 0;
    keys.push(key(back - 1, 'MORE', COLOURS.back, choice('morePages', { from: next }), 'arrow.right'));
  }
  return { name: pages.length ? 'Titan pages' : 'No cues from Titan', keys: [...keys, backKey(profile)] };
}

export function titanCuesPage(profile, cues, page) {
  const keys = cues.filter((c) => c.page === page).sort((a, b) => a.index - b.index).slice(0, profile.keyCount - 1)
    .map((cue, i) => key(i, cueTitle(cue), cue.active ? COLOURS.go : '#2A2A2A', choice('pickCue', { titanId: cue.titanId })));
  return { name: `Page ${page + 1}`, keys: [...keys, backKey(profile)] };
}

export function fadePage(profile, slot, fadeOut) {
  const cue = cueOn(profile, slot);
  const current = fadeOut ? cue?.fadeOut : cue?.fadeIn;
  const keys = [0, 0.1, 0.2, 0.25, 0.3, 0.5, 1, 3, 5].slice(0, profile.keyCount - 1).map((seconds, i) =>
    key(i, secondsText(seconds), seconds === current ? COLOURS.go : fadeOut ? '#5A2A1E' : '#1E3A5A', choice('fadeTime', { seconds })));
  return { name: fadeOut ? 'Fade out' : 'Fade in', keys: [...keys, backKey(profile)] };
}

// --- Groups ---

/** The Groups page's sets: each is a page of Titan's Groups window. */
export function readGroupSets(raw) {
  const names = Array.isArray(raw?.names) ? raw.names.filter((n) => typeof n === 'string').slice(0, 20) : [];
  return {
    names: names.length ? names : ['Set 1', 'Set 2', 'Set 3'],
    firstPage: Number.isInteger(raw?.firstPage) && raw.firstPage > 0 ? raw.firstPage : 2,
    chosen: Number.isInteger(raw?.chosen) && raw.chosen >= 0 && raw.chosen < (names.length || 3) ? raw.chosen : null,
  };
}
export const setName = (sets, set) => sets.names[set]?.trim() || `Set ${set + 1}`;
/** 0-based, as /titan/handles/Groups/<page> takes it. */
export const setTitanPage = (sets, set) => sets.firstPage - 1 + set;

export function groupSetsPage(profile, sets) {
  const keys = sets.names.slice(0, profile.keyCount - 1).map((_, set) =>
    key(set, setName(sets, set), set === sets.chosen ? COLOURS.go : COLOURS.group, choice('pickGroupSet', { set })));
  return { name: 'Group Sets', keys: [...keys, backKey(profile)] };
}

export function groupsPage(profile, sets, set, groups) {
  const setKey = Math.max(profile.keyCount - 2, 0);
  const keys = (groups ?? []).slice(0, setKey).map((g, i) => key(i, g.name.slice(0, 24), COLOURS.group, choice('pickGroup', { titanId: g.titanId })));
  if (!keys.length && setKey > 0) keys.push(key(0, groups ? `No groups on\nGroups page ${setTitanPage(sets, set) + 1}` : 'Loading...', COLOURS.grey));
  if (profile.keyCount > 1) keys.push(key(setKey, `SET\n${setName(sets, set)}`, COLOURS.page, choice('changeGroupSet'), 'square.stack.3d.up'));
  keys.push(backKey(profile));
  return { name: setName(sets, set), keys };
}
