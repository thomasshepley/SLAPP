import assert from 'node:assert/strict';
import test from 'node:test';
import { encodeProfile } from '../src/engine.js';
import * as pages from '../src/pages.js';
import { decodeAction, defaultProfile, geometry, readProfile } from '../src/profile.js';
import { engine } from './helpers.js';

test('actions as Swift writes them', () => {
  assert.deepEqual(decodeAction({ playbackGo: { userNumber: 6 } }), { type: 'playbackGo', userNumber: 6 });
  assert.deepEqual(decodeAction({ keypadDigit: { _0: 5 } }), { type: 'keypadDigit', value: 5 });
  assert.deepEqual(decodeAction({ keypadEnter: {} }), { type: 'keypadEnter' });
  for (const bad of [null, {}, 'x', { playbackGo: {} }, { adjustIntensity: { percent: 'lots' } }, { choice: { choice: 'pickGroup' } }]) assert.equal(decodeAction(bad), null);
});

test('a profile survives being saved and read back', () => {
  const profile = defaultProfile();
  const again = readProfile(JSON.parse(JSON.stringify(encodeProfile(profile))));
  assert.deepEqual(again.pages.map((p) => p.keys.map((k) => k.action)), profile.pages.map((p) => p.keys.map((k) => k.action)));
});

test('a file that is not a profile is refused, and stray keys are dropped', () => {
  for (const bad of [null, [], {}, { pages: [], keyCount: 15 }, { pages: 'x', keyCount: 15 }]) assert.throws(() => readProfile(bad));
  const read = readProfile({ keyCount: 6, pages: [{ name: 'A', keys: [{ index: 5, label: 'in' }, { index: 6, label: 'out' }, null] }] });
  assert.deepEqual(read.pages[0].keys.map((k) => k.label), ['in']);
});

test('the shipped deck is 3 wide and 5 high', () => {
  assert.deepEqual(geometry(defaultProfile()), { columns: 3, rows: 5 });
  assert.deepEqual(geometry({ keyCount: 32, orientation: 'landscape' }), { columns: 8, rows: 4 });
});

test('no page ever puts two keys in one place, or one off the deck', () => {
  for (const [keyCount, orientation] of [[15, 'portraitClockwise'], [15, 'landscape'], [32, 'landscape'], [6, 'landscape'], [2, 'landscape'], [1, 'landscape']]) {
    const profile = readProfile({ ...encodeProfile(defaultProfile()), keyCount, orientation });
    const many = Array.from({ length: 40 }, (_, i) => ({ titanId: i, page: i, index: 0, legend: `Cue ${i}`, name: `G${i}`, level: 0.5 }));
    const sets = pages.readGroupSets(null);
    for (const page of [pages.selectionPage(profile), pages.colourPage(profile), pages.menuPage(profile), pages.rigPage(profile, true),
      pages.mastersPage(profile, many), pages.mastersPage(profile, null), pages.masterLevelPage(profile, many[0]), pages.connectPage(profile, 0),
      pages.titanPagesPage(profile, many, 0), pages.titanCuesPage(profile, many, 1), pages.fadePage(profile, 0, true),
      pages.groupSetsPage(profile, sets), pages.groupsPage(profile, sets, 0, many), pages.groupsPage(profile, sets, 0, null)]) {
      const used = page.keys.map((k) => k.index);
      assert.equal(new Set(used).size, used.length, `${page.name} on ${keyCount}`);
      assert.ok(used.every((i) => i >= 0 && i < keyCount), `${page.name} on ${keyCount}: ${used}`);
    }
  }
});

test('side by side, the keypad stays put when something is selected', () => {
  const { engine: made } = engine();
  const [keypad, quick] = made.deck.views;
  made.select([101]);
  made.deck.selectionArrived();
  assert.ok(made.deck.onKeypad(keypad) && made.deck.onQuickKeys(quick));
  made.deck.show(quick, 'colour');
  made.deck.selectionArrived();
  assert.ok(made.deck.onKeypad(keypad));
});

test('on its own, a deck goes to Quick Keys and back with the selection', () => {
  const { engine: made } = engine();
  made.deck.setViews(1);
  const [view] = made.deck.views;
  made.select([101]);
  made.deck.selectionArrived();
  assert.ok(made.deck.onQuickKeys(view));
  made.select([]);
  assert.ok(made.deck.onKeypad(view));
});
