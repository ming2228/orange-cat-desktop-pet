import assert from 'node:assert/strict';
import test from 'node:test';
import { Box3, Group } from 'three';
import { makeMouse } from '../src/model.mjs';

test('the remodeled mouse fits on the pad at the corners of movement', () => {
  const { mousePad, mouse } = makeMouse(new Group());
  const pad = new Box3().setFromObject(mousePad.children[0]);
  const shape = new Box3();
  for (const x of [-0.37, 0.37]) {
    for (const z of [-0.30, 0.30]) {
      mouse.position.set(x, 0, z);
      shape.setFromObject(mouse);
      assert.ok(shape.min.x > pad.min.x && shape.max.x < pad.max.x);
      assert.ok(shape.min.z > pad.min.z && shape.max.z < pad.max.z);
      assert.ok(Math.abs(shape.min.y - pad.max.y) < 0.002, 'the mouse sits on the pad');
    }
  }
});

test('the exported mouse has separate left, right, and middle controls with English labels', () => {
  const { controls, pawContact } = makeMouse(new Group());
  assert.deepEqual(controls.map(({ label }) => label), ['Left Click', 'Right Click', 'Middle Click']);
  assert.deepEqual(controls.map(({ mask }) => mask), [1, 2, 4]);
  assert.deepEqual(controls.map(({ target }) => Math.sign(target.position.x)), [1, -1, 0]);
  assert.equal(new Set(controls.map(({ target }) => target)).size, 3);
  assert.equal(pawContact.x, 0);
});
