import assert from 'node:assert/strict';
import { test } from 'node:test';
import { createModelPreviewFrame } from '../src/model-manager.mjs';

test('the key preview reports one press per key and releases before the next key', () => {
  const frame = createModelPreviewFrame();
  assert.deepEqual(frame('keyboard', 7, 'right').newKeys, ['KeyW']);
  const held = frame('keyboard', 7.1, 'right');
  assert.deepEqual(held.keys, ['KeyW']);
  assert.deepEqual(held.newKeys, []);
  assert.equal(held.reach, 'KeyW');
  assert.equal(frame('keyboard', 7.45, 'right').reach, null);
  assert.deepEqual(frame('keyboard', 7.65, 'right').newKeys, ['KeyA']);
});

test('the mouse preview mirrors horizontal travel when the operating hand changes', () => {
  const frame = createModelPreviewFrame();
  frame('mouse', 4, 'right');
  const right = frame('mouse', 4.3, 'right');
  const left = frame('mouse', 4.3, 'left');
  assert.equal(right.mouseEngaged, true);
  assert.ok(right.mouseX > 0.1 && right.mouseX < 0.37);
  assert.equal(left.mouseX, -right.mouseX);
  assert.equal(left.mouseZ, right.mouseZ);
  const idle = frame('idle', 4.4, 'left');
  assert.equal(idle.mouseEngaged, false);
  assert.equal(idle.mouseX, 0);
  assert.equal(idle.mouseZ, 0);
});
