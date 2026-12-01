import assert from 'node:assert/strict';
import test from 'node:test';
import { dragon2dPose, paintedKey } from '../src/white-dragon-2d.mjs';

test('the 2D arms respond to independent keyboard and mouse input', () => {
  const left = dragon2dPose({ reach: 'KeyA', mouseEngaged: true, mouseX: -0.22, mouseZ: 0.15, buttons: 1 });
  const right = dragon2dPose({ reach: 'KeyL', mouseEngaged: true, mouseX: 0.22, mouseZ: 0.15, buttons: 0 });
  assert.ok(left.keyboardX < right.keyboardX);
  assert.ok(left.keyboardY > 0);
  assert.ok(left.mouseX < 0 && right.mouseX > 0);
  assert.ok(left.mouseY > right.mouseY);
  assert.ok(paintedKey('KeyQ').y < paintedKey('KeyZ').y);
  assert.equal(paintedKey('Numpad3'), undefined);
});

test('the 2D pose drops protected input and ignores stale pointer movement at rest', () => {
  const resting = dragon2dPose({});
  assert.deepEqual(dragon2dPose({ mouseX: 0.37, mouseZ: 0.30, mouseEngaged: false }), resting);
  assert.deepEqual(dragon2dPose({
    protectedInput: true, reach: 'Space', mouseX: 0.37, mouseZ: 0.30, mouseEngaged: true, buttons: 1,
  }), resting);
});
