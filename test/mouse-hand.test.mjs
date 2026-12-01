import test from 'node:test';
import assert from 'node:assert/strict';
import { Group } from 'three';
import * as model from '../src/model.mjs';
import { createPetMotion } from '../src/motion.mjs';

test("the cat's right paw works on screen left without reflecting the key labels", () => {
  const keyboard = new Group();
  const mousePad = new Group();
  keyboard.rotation.y = 0.07;
  assert.equal(typeof model.positionDesk, 'function');

  model.positionDesk(keyboard, mousePad);
  assert.deepEqual([keyboard.position.x, mousePad.position.x], [0.80, -1.42]);
  model.positionDesk(keyboard, mousePad, 'left');
  assert.deepEqual([keyboard.position.x, mousePad.position.x], [-0.80, 1.42]);
  assert.equal(keyboard.rotation.y, 0.07);
  assert.deepEqual(keyboard.scale.toArray(), [1, 1, 1]);
  model.positionDesk(keyboard, mousePad, 'right');
  assert.deepEqual([keyboard.position.x, mousePad.position.x], [0.80, -1.42]);
});

test('secure input immediately drops previous and incoming keyboard and mouse state', () => {
  const pet = createPetMotion();
  pet.update({ keys: ['KeyW'], dx: 90, dy: 80, buttons: 1 }, 1 / 60);
  const protectedFrame = pet.update({
    keys: ['KeyS'], dx: 40, dy: 25, buttons: 1, protectedInput: true,
  }, 1 / 60);
  assert.deepEqual(protectedFrame, {
    keys: [], newKeys: [], reach: null, mouseX: 0, mouseZ: 0, buttons: 0,
    newButtons: 0, mouseEngaged: false, protectedInput: true,
  });
  const resumed = pet.update({ keys: ['KeyA'], dx: -22, dy: 0, buttons: 0 }, 1 / 60);
  assert.equal(resumed.reach, 'KeyA');
  assert.ok(resumed.mouseX > 0);
});
