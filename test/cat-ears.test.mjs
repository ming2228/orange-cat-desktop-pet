import assert from 'node:assert/strict';
import test from 'node:test';
import { Group } from 'three';
import { makeCat } from '../src/model.mjs';

const idle = { mouseEngaged: false, mouseX: 0, newKeys: [], newButtons: 0 };

function findEars(cat) {
  return ['right ear', 'left ear'].map((name) => cat.head.getObjectByName(name));
}

test('the ears twitch at separate times without moving their roots', () => {
  const cat = makeCat(new Group());
  const ears = findEars(cat);
  const roots = ears.map((ear) => ear.position.clone());
  const seen = [false, false];
  for (let frame = 0; frame < 8 * 60; frame += 1) {
    cat.animateEars(frame / 60, 1 / 60, idle);
    for (const [index, ear] of ears.entries()) {
      assert.ok(ear.position.equals(roots[index]));
      if (ear.rotation.x < -0.10 && Math.abs(ears[1 - index].rotation.x) < 0.05) seen[index] = true;
    }
  }
  assert.deepEqual(seen, [true, true]);
});

test('clicks and new keys perk up the ears, and pointer movement turns them', () => {
  for (const press of [{ newKeys: ['KeyA'] }, { newButtons: 1 }]) {
    const quiet = makeCat(new Group());
    const active = makeCat(new Group());
    quiet.animateEars(0, 1 / 60, idle);
    active.animateEars(0, 1 / 60, { ...idle, ...press });
    quiet.animateEars(0.14, 1 / 60, idle);
    active.animateEars(0.14, 1 / 60, idle);
    const still = findEars(quiet);
    const moving = findEars(active);
    assert.ok(moving[0].rotation.x > still[0].rotation.x + 0.06);
    assert.ok(moving[1].rotation.x > still[1].rotation.x + 0.06);

    for (let frame = 30; frame <= 65; frame += 1) {
      quiet.animateEars(frame / 60, 1 / 60, idle);
      active.animateEars(frame / 60, 1 / 60, { ...idle, mouseEngaged: true, mouseX: 0.45 });
    }
    assert.ok(moving[1].rotation.y > still[1].rotation.y + 0.06);
  }
});
