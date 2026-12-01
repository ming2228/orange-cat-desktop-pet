import test from 'node:test';
import assert from 'node:assert/strict';
import { Group, Vector3 } from 'three';
import * as model from '../src/model.mjs';

test('the default flips the entire keyboard from its original screen-facing pose', () => {
  const keyboard = new Group();
  keyboard.position.set(-0.80, 0, 1);
  const key = new Group();
  key.position.set(-0.42, 0.28, -0.192);
  keyboard.add(key);

  assert.equal(typeof model.orientKeyboard, 'function');
  model.orientKeyboard(keyboard);
  const normal = key.getWorldPosition(new Vector3());
  assert.ok(normal.z > keyboard.position.z);

  model.orientKeyboard(keyboard, 'screen');
  const screen = key.getWorldPosition(new Vector3());
  assert.ok(screen.z < keyboard.position.z);
  assert.ok(Math.abs((normal.x + screen.x) / 2 - keyboard.position.x) < 1e-10);
  assert.ok(Math.abs((normal.z + screen.z) / 2 - keyboard.position.z) < 1e-10);
  assert.equal(normal.y, screen.y);

  model.orientKeyboard(keyboard, 'normal');
  assert.deepEqual(key.getWorldPosition(new Vector3()).toArray(), normal.toArray());
});
