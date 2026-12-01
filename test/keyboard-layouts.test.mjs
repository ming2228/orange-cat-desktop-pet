import test from 'node:test';
import assert from 'node:assert/strict';
import * as layouts from '../src/keyboard-layouts.mjs';

test('the compact and two full layouts have exactly the intended numbers of physical keys', () => {
  assert.equal(typeof layouts.keyboardLayout, 'function');
  for (const count of [64, 104, 108]) {
    const { keys } = layouts.keyboardLayout(String(count));
    assert.equal(keys.length, count);
    assert.equal(new Set(keys.map((key) => key.code)).size, count);
    assert.ok(keys.some((key) => key.code === 'Space'));
  }
  const codes = (type) => layouts.keyboardLayout(type).keys.map((key) => key.code);
  assert.ok(codes('104').includes('NumpadEnter'));
  assert.deepEqual(codes('108').filter((key) => !codes('104').includes(key)), ['F16', 'F17', 'F18', 'F19']);
});
