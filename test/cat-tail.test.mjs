import assert from 'node:assert/strict';
import test from 'node:test';
import { Group, Vector3 } from 'three';
import { makeCat } from '../src/model.mjs';

const idle = { mouseEngaged: false, mouseX: 0, keys: [], newKeys: [], newButtons: 0 };

test('the tail bends from its tip and swings farther during mouse activity', () => {
  const quiet = makeCat(new Group());
  const moving = makeCat(new Group());
  const mesh = quiet.tail.children[0];
  const root = new Vector3();
  const tip = new Vector3();
  const bends = mesh.geometry.morphAttributes.position;
  assert.equal(bends?.length, 2);
  for (const bend of bends) {
    assert.equal(root.fromBufferAttribute(bend, 0).length(), 0);
    assert.ok(tip.fromBufferAttribute(bend, bend.count - 1).length() > 0.20);
  }

  const busy = { ...idle, mouseEngaged: true, mouseX: 0.42 };
  let quietReach = 0;
  let movingReach = 0;
  for (let frame = 0; frame < 240; frame += 1) {
    quiet.animateTail(frame / 60, 1 / 60, idle);
    moving.animateTail(frame / 60, 1 / 60, busy);
    quietReach = Math.max(quietReach, Math.abs(quiet.tail.rotation.y));
    movingReach = Math.max(movingReach, Math.abs(moving.tail.rotation.y));
  }
  assert.ok(quietReach > 0.05);
  assert.ok(movingReach > quietReach + 0.05);
});

test('new keystrokes and clicks flick the tail tip and then let it settle', () => {
  for (const press of [{ newKeys: ['KeyA'] }, { newButtons: 4 }]) {
    const quiet = makeCat(new Group());
    const reacting = makeCat(new Group());
    const point = (cat) => cat.tail.children[0].morphTargetInfluences[1];
    for (let frame = 0; frame < 45; frame += 1) {
      quiet.animateTail(frame / 60, 1 / 60, idle);
      reacting.animateTail(frame / 60, 1 / 60, frame === 0 ? { ...idle, ...press } : idle);
      if (frame === 10) assert.ok(point(reacting) > point(quiet) + 0.50);
    }
    assert.equal(point(reacting), point(quiet));
  }
});
