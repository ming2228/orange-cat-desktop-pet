import test from 'node:test';
import assert from 'node:assert/strict';
import { nativeKeyboardLayout, nativeKeyboardTypes } from '../scripts/native-keyboard-layouts.mjs';

test('all native keyboard layouts have the intended number of keys within the keyboard case', () => {
  for (const type of nativeKeyboardTypes) {
    const count = type === 'mac' ? 77 : Number(type);
    const { keys, width, depth } = nativeKeyboardLayout(type);
    assert.equal(keys.length, count);
    assert.equal(new Set(keys.map((key) => key.code)).size, count);
    assert.ok(keys.some((key) => key.code === 'Space'));
    for (const [index, key] of keys.entries()) {
      assert.ok(Math.abs(key.x) + key.width / 2 <= width / 2, type + ' ' + key.code);
      assert.ok(Math.abs(key.z) + key.depth / 2 <= depth / 2, type + ' ' + key.code);
      for (const other of keys.slice(index + 1)) {
        const xClearance = Math.abs(key.x - other.x) + 1e-4 - (key.width + other.width) / 2;
        const zClearance = Math.abs(key.z - other.z) + 1e-4 - (key.depth + other.depth) / 2;
        assert.ok(xClearance >= 0 || zClearance >= 0, type + ' ' + key.code + ' ' + other.code);
      }
    }
  }
  const codes = (type) => nativeKeyboardLayout(type).keys.map((key) => key.code);
  assert.ok(codes('100').includes('NumpadEnter'));
  assert.ok(codes('104').includes('NumpadEnter'));
  assert.deepEqual(codes('108').filter((key) => !codes('104').includes(key)), ['F16', 'F17', 'F18', 'F19']);
});
