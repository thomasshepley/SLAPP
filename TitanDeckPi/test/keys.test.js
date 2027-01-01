import assert from 'node:assert/strict';
import test from 'node:test';
import * as keys from '../src/keys.js';

test('a line becomes the keys the Host types', () => {
  assert.deepEqual(keys.lineKeys('1>10@50'), ['1', 'thro', '1', '0', '@', '5', '0', 'enter']);
  assert.equal(keys.lineKeys('1a'), null);
  assert.equal(keys.lineKeys(''), null);
});

test('which fixtures a line names', () => {
  assert.deepEqual(keys.typedFixtures('102'), [102]);
  assert.deepEqual(keys.typedFixtures('1>3@50'), [1, 2, 3]);
  assert.deepEqual(keys.typedFixtures('3>1'), [3, 2, 1]);
  for (const text of ['@50', '1>', '1>2>3', '1>99999']) assert.equal(keys.typedFixtures(text), null);
});

test('the level a line sets; one digit is ambiguous on Titan', () => {
  assert.equal(keys.typedLevel('101@50'), 50);
  assert.equal(keys.typedLevel('@@'), 100);
  assert.equal(keys.typedLevel('@05'), 5);
  assert.equal(keys.typedLevel('101@5'), null);
  assert.equal(keys.typedLevel('101'), null);
});

test('levels below ten are typed as two digits', () => {
  assert.deepEqual(keys.levelKeys(5), ['@', '0', '5', 'enter']);
  assert.deepEqual(keys.levelKeys(0), ['@', '0', 'enter']);
  assert.deepEqual(keys.levelKeys(130), ['@', '1', '0', '0', 'enter']);
});

test('a selection typed back', () => {
  assert.equal(keys.selectingKeys([15, 1, 2, 3, 20, 21]).join(' '), '1 thro 3 and 1 5 and 2 0 and 2 1 enter');
  assert.deepEqual(keys.selectingKeys([]), []);
});

test('a faded flash ends exactly where it should', () => {
  const steps = keys.rampSteps(80, 0, 5);
  assert.equal(steps.length, 12);
  assert.equal(steps.at(-1).percent, 0);
  assert.deepEqual(keys.rampSteps(50, 50, 1), []);
});

test('selections as text, and the strip that steps through them', () => {
  assert.equal(keys.selectionText([1, 2, 3, 7, 9, 11, 13, 14]), '1-3, 7, 9, 11 +2');
  const fixtures = [1, 3, 5, 7];
  assert.deepEqual(keys.selectionStrip(fixtures, 0, 3), { labels: ['1', '3', '+2\nmore'], next: 2 });
  assert.deepEqual(keys.selectionStrip(fixtures, 2, 3), { labels: ['5', '7', ''], next: 0 });
});
