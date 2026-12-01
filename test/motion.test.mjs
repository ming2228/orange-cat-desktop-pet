import test from 'node:test';
import assert from 'node:assert/strict';
import { createPetMotion } from '../src/motion.mjs';

test("mouse movement follows the cat's own left, right, forward, and back", () => {
  for (const [dx, dy, expectedX, expectedZ] of [
    [20, 0, -1, 0],
    [-20, 0, 1, 0],
    [0, -20, 0, 1],
    [0, 20, 0, -1],
  ]) {
    const frame = createPetMotion().update({ keys: [], dx, dy, buttons: 0 }, 1 / 60);
    assert.equal(Math.sign(frame.mouseX), expectedX);
    assert.equal(Math.sign(frame.mouseZ), expectedZ);
  }
});

test('left-hand mouse movement mirrors the horizontal axis only', () => {
  for (const [dx, dy] of [[24, -18], [-24, 18]]) {
    const input = { keys: [], dx, dy, buttons: 0 };
    const right = createPetMotion().update(input, 1 / 60, 'right');
    const left = createPetMotion().update(input, 1 / 60, 'left');
    assert.equal(left.mouseX, -right.mouseX);
    assert.equal(left.mouseZ, right.mouseZ);
  }
});

test('held keys and mouse movement drive independent targets in the same frame', () => {
  const motion = createPetMotion();
  const frame = motion.update({ keys: ['KeyW', 'Space'], dx: 60, dy: -40, buttons: 1 }, 1 / 60);
  assert.deepEqual(frame.keys, ['KeyW', 'Space']);
  assert.equal(frame.reach, 'Space');
  assert.ok(frame.mouseX < 0);
  assert.ok(frame.mouseZ > 0);
  assert.equal(frame.buttons, 1);
});

test('releasing keys clears the reach and leaves the mouse free to move', () => {
  const motion = createPetMotion();
  motion.update({ keys: ['KeyW'], dx: 80, dy: 0, buttons: 1 }, 1 / 60);
  const frame = motion.update({ keys: [], dx: -180, dy: 0, buttons: 0 }, 1 / 60);
  assert.deepEqual(frame.keys, []);
  assert.equal(frame.reach, null);
  assert.ok(frame.mouseX > 0);
  assert.equal(frame.buttons, 0);
});

test('a large pointer motion stays inside the mouse pad and settles at rest', () => {
  const motion = createPetMotion();
  let frame = motion.update({ keys: [], dx: 100000, dy: -100000, buttons: 0 }, 1);
  assert.ok(Math.abs(frame.mouseX) <= 0.37 && Math.abs(frame.mouseZ) <= 0.30);
  for (let index = 0; index < 240; index += 1) {
    frame = motion.update({ keys: [], dx: 0, dy: 0, buttons: 0 }, 1 / 60);
  }
  assert.ok(Math.abs(frame.mouseX) < 0.02);
  assert.ok(Math.abs(frame.mouseZ) < 0.02);
});

test('the mouse paw releases only after the pointer returns to center', () => {
  const motion = createPetMotion();
  const idle = { keys: [], dx: 0, dy: 0, buttons: 0 };
  assert.equal(motion.update(idle, 1 / 60).mouseEngaged, false);
  assert.equal(motion.update({ ...idle, dx: 60 }, 1 / 60).mouseEngaged, true);
  for (let index = 0; index < 45; index += 1) motion.update(idle, 1 / 60);
  const returning = motion.update(idle, 1 / 60);
  assert.equal(returning.mouseEngaged, true);
  assert.notEqual(returning.mouseX, 0);
  for (let index = 0; index < 80; index += 1) motion.update(idle, 1 / 60);
  const centered = motion.update(idle, 1 / 60);
  assert.equal(centered.mouseEngaged, false);
  assert.equal(centered.mouseX, 0);
  assert.equal(centered.mouseZ, 0);
  assert.equal(motion.update({ ...idle, buttons: 4 }, 1 / 60).mouseEngaged, true);
});

test('bubbles trigger on the press edge, including a quick middle click', () => {
  const motion = createPetMotion();
  const held = { keys: ['KeyW'], dx: 0, dy: 0, buttons: 4 };
  const press = motion.update(held, 1 / 60);
  assert.deepEqual(press.newKeys, ['KeyW']);
  assert.equal(press.newButtons, 4);
  const repeat = motion.update(held, 1 / 60);
  assert.deepEqual(repeat.newKeys, []);
  assert.equal(repeat.newButtons, 0);
  motion.update({ ...held, buttons: 0 }, 1 / 60);
  const tap = motion.update({ ...held, buttons: 0, buttonPresses: 4 }, 1 / 60);
  assert.equal(tap.newButtons, 4);
});

test('two taps seen in adjacent samples each trigger a key bubble', () => {
  const motion = createPetMotion();
  const input = { keys: ['KeyW'], keyPresses: ['KeyW'], dx: 0, dy: 0, buttons: 0 };
  assert.deepEqual(motion.update(input, 1 / 60).newKeys, ['KeyW']);
  assert.deepEqual(motion.update(input, 1 / 60).newKeys, ['KeyW']);
  assert.deepEqual(motion.update({ ...input, keyPresses: [] }, 1 / 60).newKeys, []);
});
